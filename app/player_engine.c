// Plain-C GStreamer playbin3 gapless engine. See player_engine.h for the contract.
// Readable like Go: small flat functions, early returns, explicit ownership.
//
// Ownership: the Player owns one ref on playbin3 (ref_sink at creation, unref at
// free), the GMainContext/GMainLoop/GThread, the bus and position GSources, and
// the g_strdup'd strings. playbin owns the audio-sink ref we hand it. Commands
// are marshalled to the loop thread so all shared state lives on one thread;
// next_uri is the one field the streaming thread touches, under lock.
#include <gst/gst.h>
#include <glib/gstdio.h>
#include <string.h>
#include <pulse/pulseaudio.h>

#include "player_engine.h"

// Audio-only: audio | soft-volume. Never the 0x717 default — its video sinks
// crash on FLAC cover art. soft-volume keeps playbin's volume
// element so volume control needs no separate gain stage.
// download: the song in a file of its own while it plays. Over plain HTTP, a seek in a
// FLAC with no seek table (FFmpeg writes none) landed in the wrong place, or on an error.
#define AUDIO_FLAGS (0x2 | 0x10 | 0x80)

struct Player {
	GstElement *playbin; // owned ref
	GMainContext *ctx;   // owned; dedicated, so sources never leak into Qt's loop
	GMainLoop *loop;     // owned
	GThread *thread;     // owned, joined on free
	GSource *bus_source; // owned watch on ctx
	GSource *pos_source; // owned 100 ms timeout on ctx

	GMutex lock;       // guards next_uri, spliced, next_rg and rgvol (streaming thread vs loop thread)
	char *next_uri;    // owned; NULL or "" = none
	char *spliced;     // owned; the next song, handed to playbin but not heard yet; else NULL
	int next_rg;       // the next song's ReplayGain mode, applied at the splice
	GstElement *rgvol; // borrowed: playbin's audio-filter ref keeps it alive; NULL = off
	double preamp;     // dB added to the tag's gain (settings)
	char *sink_factory; // owned; "pulsesink", or $RYUGIN_AUDIOSINK
	char *device;      // owned; "" = server default (no pin)

	PlayerStateFn on_state;
	PlayerTrackFn on_track;
	PlayerErrorFn on_error;
	void *ud;

	char *uri;          // owned; the song heard
	int rg;             // its ReplayGain mode
	char *next_error;   // owned; the next song cannot play: told when this one is over
	int next_code;      // its GError code
	int stuck;          // ticks since the position moved, once next_error is set
	long reload_ms;     // where the song being loaded again goes on; -1 = not loading
	int reload_play;    // and whether it plays then
	int retry;          // Play after a pause: a sound server gone meanwhile shows only now

	GstState cur_state; // last playbin state from the bus
	int status;         // MediaStatus
	long pos_ms, dur_ms;
	long last_pos, last_dur; // last emitted, to emit on change only
	int last_state, last_status;
};

// One command marshalled to the loop thread. str/ms owned by the Cmd.
typedef struct {
	Player *p;
	char *str;
	long ms;
	int rg;       // ReplayGain mode (setUri/setNextUri/setRg)
	double preamp; // dB (setRg)
} Cmd;

static Cmd *cmd_new(Player *p, const char *str, long ms, int rg, double preamp)
{
	Cmd *c = g_new0(Cmd, 1);
	c->p = p;
	c->str = g_strdup(str);
	c->ms = ms;
	c->rg = rg;
	c->preamp = preamp;
	return c;
}

static void cmd_free(gpointer d)
{
	Cmd *c = d;
	g_free(c->str);
	g_free(c);
}

// Post a command to the loop thread. The destroy notify frees the Cmd even if
// the source is never dispatched (e.g. torn down during player_free).
static void post(Player *p, GSourceFunc fn, Cmd *c)
{
	g_main_context_invoke_full(p->ctx, G_PRIORITY_DEFAULT, fn, c, cmd_free);
}

static int state_to_playback(GstState s)
{
	switch (s) {
	case GST_STATE_PLAYING:
		return PlayerPlaying;
	case GST_STATE_PAUSED:
		return PlayerPaused;
	default:
		return PlayerStopped;
	}
}

// Emit the state callback only when something changed. Loop thread only.
static void emit_if_changed(Player *p)
{
	int state = p->status == PlayerEndOfMedia ? PlayerStopped :
		p->reload_ms >= 0 ? (p->reload_play ? PlayerPlaying : PlayerPaused) :
		state_to_playback(p->cur_state);
	if (p->pos_ms == p->last_pos && p->dur_ms == p->last_dur &&
	    state == p->last_state && p->status == p->last_status)
		return;
	p->last_pos = p->pos_ms;
	p->last_dur = p->dur_ms;
	p->last_state = state;
	p->last_status = p->status;
	if (p->on_state)
		p->on_state(p->ud, p->pos_ms, p->dur_ms, state, p->status);
}

// Which sound server answers: stock PulseAudio names its droid sinks "sink.*" and its
// media volume only reaches the x-maemo role (module-stream-restore-nemo). PipeWire
// (Tenrai) names the sink "droid-sink" and carries the media step on the multimedia
// role-loopback, which the music role rides. The stream must take the role that the
// platform's slider actually moves, or it plays at full volume, deaf to the slider.
// Any failure -> music: the Tenrai behaviour, never a regression.
static const char *media_role_for(const char *default_sink)
{
	return default_sink && g_str_has_prefix(default_sink, "sink.") ? "x-maemo" : "music";
}

struct vol_probe {
	pa_mainloop *ml;
	const char *role;
};

static void probe_info_cb(pa_context *c, const pa_server_info *i, void *ud)
{
	struct vol_probe *p = ud;
	if (i)
		p->role = media_role_for(i->default_sink_name);
	// Disconnect, then let probe_state_cb quit on TERMINATED: libpulse frees its
	// protocol state only once the context is fully down, not on a bare quit.
	pa_context_disconnect(c);
}

static void probe_state_cb(pa_context *c, void *ud)
{
	struct vol_probe *p = ud;
	switch (pa_context_get_state(c)) {
	case PA_CONTEXT_READY: {
		pa_operation *op = pa_context_get_server_info(c, probe_info_cb, p);
		if (op)
			pa_operation_unref(op);
		else
			pa_mainloop_quit(p->ml, 0);
		break;
	}
	case PA_CONTEXT_FAILED:
	case PA_CONTEXT_TERMINATED:
		pa_mainloop_quit(p->ml, 0);
		break;
	default:
		break;
	}
}

static void probe_timeout_cb(pa_mainloop_api *api, pa_time_event *e,
                             const struct timeval *tv, void *ud)
{
	struct vol_probe *p = ud;
	(void)api; (void)e; (void)tv;
	pa_mainloop_quit(p->ml, 0);
}

// The media role for the sound server that answers (see media_role_for).
static const char *server_media_role(void)
{
	struct vol_probe p = { .ml = NULL, .role = "music" };
	p.ml = pa_mainloop_new();
	if (!p.ml)
		return p.role;
	pa_mainloop_api *api = pa_mainloop_get_api(p.ml);
	pa_context *c = pa_context_new(api, "ryugin-volume");
	if (!c) {
		pa_mainloop_free(p.ml);
		return p.role;
	}
	pa_context_set_state_callback(c, probe_state_cb, &p);
	if (pa_context_connect(c, NULL, PA_CONTEXT_NOAUTOSPAWN, NULL) < 0) {
		pa_context_unref(c);
		pa_mainloop_free(p.ml);
		return p.role;
	}
	// Bound the wait: a local server answers in ms; never block the pipeline on it.
	struct timeval now;
	pa_gettimeofday(&now);
	now.tv_sec += 1;
	pa_time_event *te = api->time_new(api, &now, probe_timeout_cb, &p);
	pa_mainloop_run(p.ml, NULL);
	if (te)
		api->time_free(te);
	pa_context_disconnect(c);
	pa_context_unref(c);
	pa_mainloop_free(p.ml);
	return p.role;
}

// Build the audio sink. pulsesink carries the media role the platform's volume slider
// moves (x-maemo on stock PulseAudio, music on Tenrai) and the app's name and icon, as
// mixers show them (volume.go finds the stream by this process's id). The device is
// pinned only when one was asked for: else the sound server moves the stream to each
// new default output. The tests swap the factory to fakesink so this same path runs
// without a sound server.
static GstElement *make_sink(Player *p)
{
	GstElement *sink = gst_element_factory_make(p->sink_factory, "audio-sink");
	if (!sink)
		return NULL;
	gst_object_ref_sink(sink);
	if (g_strcmp0(p->sink_factory, "pulsesink") == 0) {
		GstStructure *props = gst_structure_new("props", "media.role", G_TYPE_STRING,
			server_media_role(),
			"application.icon_name", G_TYPE_STRING, "ryugin", NULL);
		g_object_set(sink, "client-name", "Ryūgin", "stream-properties", props, NULL);
		gst_structure_free(props);
	}
	if (p->device && *p->device &&
	    g_object_class_find_property(G_OBJECT_GET_CLASS(sink), "device"))
		g_object_set(sink, "device", p->device, NULL);
	return sink;
}

// Hand playbin a ref, then drop ours: playbin owns the sink and unrefs the old
// one when replaced.
static void install_sink(Player *p, GstElement *sink)
{
	g_object_set(p->playbin, "audio-sink", sink, NULL);
	gst_object_unref(sink);
}

// --- ReplayGain: rgvolume ! rglimiter as playbin's audio-filter --------------
//
// rgvolume reads the stream's own ReplayGain / R128 tags (R128 wins when both
// are there), so the gain switches sample-exact at the gapless splice — no
// server round-trip, no second gain stage. album-mode picks the album gain over
// the track gain. rglimiter keeps a positive gain from clipping. Off = no filter
// in the pipeline at all, bit-perfect as before.

// Build the filter bin and hand it to playbin (which owns it, as the sink).
// Returns the rgvolume inside, borrowed: playbin's ref keeps it alive while
// installed. NULL when the plugin is missing — playback then stays unfiltered.
static GstElement *make_rg(Player *p)
{
	GstElement *vol = gst_element_factory_make("rgvolume", "rg-volume");
	GstElement *lim = gst_element_factory_make("rglimiter", "rg-limiter");
	if (!vol || !lim) {
		if (vol)
			gst_object_unref(vol);
		if (lim)
			gst_object_unref(lim);
		return NULL;
	}
	g_object_set(vol, "pre-amp", p->preamp, NULL);
	GstElement *bin = gst_bin_new("rg-bin");
	gst_bin_add_many(GST_BIN(bin), vol, lim, NULL);
	gst_element_link(vol, lim);
	GstPad *sink = gst_element_get_static_pad(vol, "sink");
	GstPad *src = gst_element_get_static_pad(lim, "src");
	gst_element_add_pad(bin, gst_ghost_pad_new("sink", sink));
	gst_element_add_pad(bin, gst_ghost_pad_new("src", src));
	gst_object_unref(sink);
	gst_object_unref(src);
	gst_object_ref_sink(bin);
	g_object_set(p->playbin, "audio-filter", bin, NULL);
	gst_object_unref(bin); // playbin took its own ref
	return vol;
}

// Match the filter to the mode: install, remove, or just retune. The lock is
// held: the streaming thread reads rgvol at the splice.
static void rg_install(Player *p, int mode)
{
	if (mode > 0 && !p->rgvol) {
		p->rgvol = make_rg(p);
	} else if (mode == 0 && p->rgvol) {
		g_object_set(p->playbin, "audio-filter", NULL, NULL);
		p->rgvol = NULL;
	}
	if (p->rgvol)
		g_object_set(p->rgvol, "album-mode", mode == PlayerRgAlbum, "pre-amp", p->preamp, NULL);
}

// --- streaming thread: the one pure-C gapless handler ---------------------

static gboolean do_rg_at_splice(gpointer d); // defined with the loop-thread commands

// about-to-finish runs on the streaming thread. Set the next uri here in pure C
// (no Go, no mainthread.Wait); this song still sounds for a second or two, so the
// track callback waits for STREAM_START. Consume next_uri: QML recomputes it on
// trackChanged.
static void on_about_to_finish(GstElement *playbin, gpointer d)
{
	Player *p = d;
	g_mutex_lock(&p->lock);
	char *next = p->next_uri;
	p->next_uri = NULL;
	int nrg = p->next_rg;
	if (p->rgvol) // the gain flips with the splice, sample-exact
		g_object_set(p->rgvol, "album-mode", nrg == PlayerRgAlbum, NULL);
	int fix = (nrg > 0 && !p->rgvol) || (nrg == 0 && p->rgvol);
	g_mutex_unlock(&p->lock);
	if (!next || !*next) {
		g_free(next);
		return; // empty: let playbin reach EOS
	}
	g_object_set(playbin, "uri", next, NULL);
	if (fix) // the filter itself must appear or go: the loop thread does that
		post(p, do_rg_at_splice, cmd_new(p, NULL, 0, nrg, 0));
	g_mutex_lock(&p->lock);
	g_free(p->spliced);
	p->spliced = next;
	g_mutex_unlock(&p->lock);
}

// --- loop thread: bus, position, commands ---------------------------------

// The next song becomes the one heard. FALSE: none was handed to playbin.
static gboolean splice(Player *p)
{
	g_mutex_lock(&p->lock);
	char *uri = p->spliced;
	p->spliced = NULL;
	int rg = p->next_rg;
	g_mutex_unlock(&p->lock);
	if (!uri)
		return FALSE;
	g_free(p->uri);
	p->uri = uri;
	p->rg = rg;
	p->pos_ms = p->dur_ms = 0;
	if (p->on_track)
		p->on_track(p->ud, uri);
	return TRUE;
}

// Take the next song back from playbin, which goes on with (or back to) the one heard.
// FALSE: none was handed over.
static gboolean unsplice(Player *p)
{
	g_clear_pointer(&p->next_error, g_free);
	g_mutex_lock(&p->lock);
	char *uri = p->spliced;
	p->spliced = NULL;
	if (uri && !p->next_uri)
		p->next_uri = uri;
	else
		g_free(uri);
	if (uri)
		rg_install(p, p->rg);
	g_mutex_unlock(&p->lock);
	if (uri)
		g_object_set(p->playbin, "uri", p->uri, NULL);
	return uri != NULL;
}

// Load the song again from nothing, a new stream to the sound server included, and go
// on at ms (on_bus, once it is ready).
static void reload(Player *p, long ms, int play)
{
	gst_element_set_state(p->playbin, GST_STATE_NULL);
	p->cur_state = GST_STATE_NULL;
	p->status = PlayerLoading;
	p->pos_ms = p->reload_ms = ms;
	p->reload_play = play;
	gst_element_set_state(p->playbin, GST_STATE_PAUSED);
	emit_if_changed(p);
}

// Playback is over with an error. NULL: playbin would stay "playing", mute, and deaf to
// Play. A next song that failed is the one heard from now on.
static void fail(Player *p, int code, const char *what)
{
	char *msg = g_strdup(what);
	gst_element_set_state(p->playbin, GST_STATE_NULL);
	p->cur_state = GST_STATE_NULL;
	p->status = PlayerInvalid;
	p->reload_ms = -1;
	p->retry = 0;
	g_clear_pointer(&p->next_error, g_free);
	splice(p);
	emit_if_changed(p);
	if (p->on_error)
		p->on_error(p->ud, code, msg);
	g_free(msg);
}

static void on_error_msg(Player *p, GstMessage *msg)
{
	GError *err = NULL;
	gst_message_parse_error(msg, &err, NULL);
	g_mutex_lock(&p->lock);
	int ahead = p->spliced != NULL;
	g_mutex_unlock(&p->lock);
	if (GST_OBJECT_FLAG_IS_SET(GST_MESSAGE_SRC(msg), GST_ELEMENT_FLAG_SINK))
		ahead = 0; // the sound server, not a song
	if (ahead) { // the song heard plays to its end first (on_position)
		if (!p->next_error) {
			p->next_error = g_strdup(err->message);
			p->next_code = err->code;
			p->stuck = 0;
		}
	} else if (p->retry) {
		p->retry = 0;
		reload(p, p->pos_ms, 1);
	} else {
		fail(p, err->code, err->message);
	}
	g_error_free(err);
}

static gboolean on_bus(GstBus *bus, GstMessage *msg, gpointer d)
{
	Player *p = d;
	(void)bus;
	switch (GST_MESSAGE_TYPE(msg)) {
	case GST_MESSAGE_STATE_CHANGED: {
		if (GST_MESSAGE_SRC(msg) != GST_OBJECT(p->playbin))
			break;
		GstState old_state, new_state;
		gst_message_parse_state_changed(msg, &old_state, &new_state, NULL);
		p->cur_state = new_state;
		if (new_state == GST_STATE_PLAYING && (p->status == PlayerLoading || p->status == PlayerBuffering))
			p->status = PlayerBuffered;
		if (new_state == GST_STATE_PAUSED && p->status == PlayerLoading)
			p->status = PlayerLoaded;
		emit_if_changed(p);
		break;
	}
	case GST_MESSAGE_BUFFERING: {
		gint pct = 0;
		gst_message_parse_buffering(msg, &pct);
		p->status = pct < 100 ? PlayerBuffering : PlayerBuffered;
		emit_if_changed(p);
		break;
	}
	case GST_MESSAGE_STREAM_START:
		if (splice(p))
			emit_if_changed(p);
		break;
	case GST_MESSAGE_ASYNC_DONE: { // the song loaded again is ready: on from where it was
		long ms = p->reload_ms;
		if (ms < 0)
			break;
		p->reload_ms = -1;
		if (ms > 0)
			gst_element_seek_simple(p->playbin, GST_FORMAT_TIME,
				GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_KEY_UNIT, (gint64)ms * GST_MSECOND);
		if (p->reload_play)
			gst_element_set_state(p->playbin, GST_STATE_PLAYING);
		break;
	}
	case GST_MESSAGE_EOS:
		if (p->next_error) {
			fail(p, p->next_code, p->next_error);
			break;
		}
		// With a next uri set, about-to-finish already swapped it and playbin
		// suppresses this EOS. Reaching here means the queue truly ended.
		p->status = PlayerEndOfMedia;
		p->pos_ms = p->dur_ms;
		emit_if_changed(p);
		break;
	case GST_MESSAGE_ERROR:
		on_error_msg(p, msg);
		break;
	default:
		break;
	}
	return G_SOURCE_CONTINUE;
}

// 100 ms position push. Query only while playing; emit on change.
static gboolean on_position(gpointer d)
{
	Player *p = d;
	if (p->cur_state != GST_STATE_PLAYING || p->status == PlayerEndOfMedia)
		return G_SOURCE_CONTINUE;
	long was = p->pos_ms;
	gint64 pos = 0, dur = 0;
	if (gst_element_query_position(p->playbin, GST_FORMAT_TIME, &pos))
		p->pos_ms = (long)(pos / GST_MSECOND);
	if (gst_element_query_duration(p->playbin, GST_FORMAT_TIME, &dur))
		p->dur_ms = (long)(dur / GST_MSECOND);
	if (p->pos_ms != was)
		p->retry = p->stuck = 0;
	else if (p->next_error && ++p->stuck > 4) { // over: playbin tells no end after an error
		fail(p, p->next_code, p->next_error);
		return G_SOURCE_CONTINUE;
	}
	emit_if_changed(p);
	return G_SOURCE_CONTINUE;
}

static gboolean do_set_uri(gpointer d)
{
	Cmd *c = d;
	Player *p = c->p;
	g_mutex_lock(&p->lock);
	rg_install(p, c->rg); // before the rebuild below, so the filter is in the new chain
	g_clear_pointer(&p->spliced, g_free);
	g_mutex_unlock(&p->lock);
	g_clear_pointer(&p->next_error, g_free);
	g_free(p->uri);
	p->uri = g_strdup(c->str);
	p->rg = c->rg;
	p->reload_ms = -1;
	p->retry = 0;
	gst_element_set_state(p->playbin, GST_STATE_READY); // stop current, async preroll next
	g_object_set(p->playbin, "uri", c->str, NULL);
	p->status = PlayerLoading;
	p->pos_ms = 0;
	gst_element_set_state(p->playbin, GST_STATE_PLAYING);
	emit_if_changed(p);
	return G_SOURCE_REMOVE;
}

static gboolean do_set_next_uri(gpointer d)
{
	Cmd *c = d;
	Player *p = c->p;
	g_mutex_lock(&p->lock);
	g_free(p->next_uri);
	p->next_uri = g_strdup(c->str && *c->str ? c->str : NULL);
	p->next_rg = c->rg;
	g_mutex_unlock(&p->lock);
	return G_SOURCE_REMOVE;
}

// The splice asked for a filter the current chain does not have (the setting
// changed mid-song): install or remove it on the loop thread. playbin may hold
// the change until the next rebuild; the album-mode flip already happened.
static gboolean do_rg_at_splice(gpointer d)
{
	Cmd *c = d;
	Player *p = c->p;
	g_mutex_lock(&p->lock);
	rg_install(p, c->rg);
	g_mutex_unlock(&p->lock);
	return G_SOURCE_REMOVE;
}

// Live settings change: mode + pre-amp on the current song.
static gboolean do_set_rg(gpointer d)
{
	Cmd *c = d;
	Player *p = c->p;
	g_mutex_lock(&p->lock);
	p->preamp = c->preamp;
	p->rg = c->rg;
	rg_install(p, c->rg);
	g_mutex_unlock(&p->lock);
	return G_SOURCE_REMOVE;
}

static gboolean do_play(gpointer d)
{
	Cmd *c = d;
	Player *p = c->p;
	if (p->status == PlayerInvalid) {
		reload(p, p->pos_ms, 1);
		return G_SOURCE_REMOVE;
	}
	if (p->reload_ms >= 0) {
		p->reload_play = 1;
		emit_if_changed(p);
		return G_SOURCE_REMOVE;
	}
	if (p->status == PlayerEndOfMedia)
		p->status = PlayerBuffered;
	p->retry = p->cur_state == GST_STATE_PAUSED && p->status != PlayerLoading;
	gst_element_set_state(p->playbin, GST_STATE_PLAYING);
	emit_if_changed(p);
	return G_SOURCE_REMOVE;
}

static gboolean do_pause(gpointer d)
{
	Cmd *c = d;
	Player *p = c->p;
	if (p->reload_ms >= 0) {
		p->reload_play = 0;
		emit_if_changed(p);
	} else if (p->status != PlayerInvalid) { // failed: nothing to pause
		gst_element_set_state(p->playbin, GST_STATE_PAUSED);
	}
	return G_SOURCE_REMOVE;
}

static gboolean do_stop(gpointer d)
{
	Cmd *c = d;
	Player *p = c->p;
	p->reload_ms = -1;
	gst_element_set_state(p->playbin, GST_STATE_READY);
	unsplice(p); // Play starts the song shown, not the next one
	p->status = PlayerLoaded;
	p->pos_ms = 0;
	emit_if_changed(p);
	return G_SOURCE_REMOVE;
}

static gboolean do_seek(gpointer d)
{
	Cmd *c = d;
	Player *p = c->p;
	if (p->reload_ms >= 0 || p->status == PlayerInvalid) { // where it will start
		p->pos_ms = c->ms;
		if (p->reload_ms >= 0)
			p->reload_ms = c->ms;
		emit_if_changed(p);
		return G_SOURCE_REMOVE;
	}
	if (unsplice(p)) { // playbin is at the next song already
		reload(p, c->ms, p->cur_state == GST_STATE_PLAYING);
		return G_SOURCE_REMOVE;
	}
	if (p->status == PlayerEndOfMedia)
		p->status = PlayerBuffered;
	gst_element_seek_simple(p->playbin, GST_FORMAT_TIME,
		GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_KEY_UNIT, (gint64)c->ms * GST_MSECOND);
	emit_if_changed(p);
	return G_SOURCE_REMOVE;
}

// Recreate the sink (Qt's followOutput pattern: setting the device property on a
// live sink can stall, a fresh element re-attaches cleanly).
static gboolean do_set_device(gpointer d)
{
	Cmd *c = d;
	Player *p = c->p;
	g_free(p->device);
	p->device = g_strdup(c->str ? c->str : "");
	GstElement *sink = make_sink(p);
	if (sink)
		install_sink(p, sink);
	return G_SOURCE_REMOVE;
}

// --- public API (any thread; commands run on the loop thread) ---------------

void player_set_uri(Player *p, const char *uri, int rg)
{
	post(p, do_set_uri, cmd_new(p, uri, 0, rg, 0));
}

void player_set_next_uri(Player *p, const char *uri, int rg)
{
	post(p, do_set_next_uri, cmd_new(p, uri, 0, rg, 0));
}

void player_set_rg(Player *p, int rg, double preamp)
{
	post(p, do_set_rg, cmd_new(p, NULL, 0, rg, preamp));
}

void player_play(Player *p)
{
	post(p, do_play, cmd_new(p, NULL, 0, 0, 0));
}

void player_pause(Player *p)
{
	post(p, do_pause, cmd_new(p, NULL, 0, 0, 0));
}

void player_stop(Player *p)
{
	post(p, do_stop, cmd_new(p, NULL, 0, 0, 0));
}

void player_seek(Player *p, long ms)
{
	post(p, do_seek, cmd_new(p, NULL, ms, 0, 0));
}

void player_set_device(Player *p, const char *sink_name)
{
	post(p, do_set_device, cmd_new(p, sink_name, 0, 0, 0));
}

// --- lifecycle -------------------------------------------------------------

static gpointer engine_thread(gpointer d)
{
	Player *p = d;
	g_main_context_push_thread_default(p->ctx);

	GstBus *bus = gst_element_get_bus(p->playbin);
	p->bus_source = gst_bus_create_watch(bus);
	g_source_set_callback(p->bus_source, (GSourceFunc)on_bus, p, NULL);
	g_source_attach(p->bus_source, p->ctx);
	gst_object_unref(bus);

	p->pos_source = g_timeout_source_new(100);
	g_source_set_callback(p->pos_source, on_position, p, NULL);
	g_source_attach(p->pos_source, p->ctx);

	g_main_loop_run(p->loop);
	g_main_context_pop_thread_default(p->ctx);
	return NULL;
}

// The songs a killed run left behind: the download flag's files, <program>-XXXXXX in the
// user's cache folder. One still played by another window stays readable to it.
static void sweep_downloads(void)
{
	const char *dir = g_get_user_cache_dir();
	GDir *d = g_dir_open(dir, 0, NULL);
	char *prefix = g_strdup_printf("%s-", g_get_prgname() ? g_get_prgname() : "(null)");
	const char *name;
	while (d && (name = g_dir_read_name(d))) {
		char *path = g_build_filename(dir, name, NULL);
		if (g_str_has_prefix(name, prefix) && strlen(name) == strlen(prefix) + 6 &&
		    g_file_test(path, G_FILE_TEST_IS_REGULAR))
			g_unlink(path);
		g_free(path);
	}
	if (d)
		g_dir_close(d);
	g_free(prefix);
}

Player *player_new(PlayerStateFn sf, PlayerTrackFn tf, PlayerErrorFn ef, void *ud)
{
	gst_init(NULL, NULL);
	sweep_downloads();
	Player *p = g_new0(Player, 1);
	p->on_state = sf;
	p->on_track = tf;
	p->on_error = ef;
	p->ud = ud;
	g_mutex_init(&p->lock);
	const char *factory = g_getenv("RYUGIN_AUDIOSINK"); // fakesink: a silent run
	p->sink_factory = g_strdup(factory && *factory ? factory : "pulsesink");
	p->device = g_strdup("");
	p->status = PlayerNoMedia;
	p->cur_state = GST_STATE_NULL;
	p->reload_ms = -1;
	p->last_state = -1; // force the first emit
	p->last_status = -1;

	p->ctx = g_main_context_new();
	p->loop = g_main_loop_new(p->ctx, FALSE);
	p->playbin = gst_element_factory_make("playbin3", "ryugin-player");
	gst_object_ref_sink(p->playbin);
	g_object_set(p->playbin, "flags", AUDIO_FLAGS, NULL);
	GstElement *sink = make_sink(p);
	if (sink)
		install_sink(p, sink);
	g_signal_connect(p->playbin, "about-to-finish", G_CALLBACK(on_about_to_finish), p);

	p->thread = g_thread_new("ryugin-engine", engine_thread, p);
	return p;
}

void player_free(Player *p)
{
	if (!p)
		return;
	g_main_loop_quit(p->loop);
	g_thread_join(p->thread); // loop thread stopped: no concurrent access below

	p->on_state = NULL; // teardown must not call back into the app
	p->on_track = NULL;
	p->on_error = NULL;

	if (p->bus_source) {
		g_source_destroy(p->bus_source);
		g_source_unref(p->bus_source);
	}
	if (p->pos_source) {
		g_source_destroy(p->pos_source);
		g_source_unref(p->pos_source);
	}
	// Dispatch any command idles still queued so their Cmd is freed and they
	// drop their ref on the context (a live source would keep the context alive).
	while (g_main_context_iteration(p->ctx, FALSE)) {
	}

	gst_element_set_state(p->playbin, GST_STATE_NULL);
	gst_object_unref(p->playbin);
	g_free(p->next_uri);
	g_free(p->spliced);
	g_free(p->uri);
	g_free(p->next_error);
	g_free(p->sink_factory);
	g_free(p->device);
	g_mutex_clear(&p->lock);
	g_main_loop_unref(p->loop);
	g_main_context_unref(p->ctx);
	g_free(p);
}

#ifdef PLAYER_ENGINE_TEST
// Host-proof seam only; compiled out of the app. Reach the real playbin
// to attach a silent sink / pad probe, and pick the sink factory so the
// device-recreate path runs without a sound server.
GstElement *player_test_playbin(Player *p)
{
	return p->playbin;
}

void player_test_set_sink_factory(Player *p, const char *factory)
{
	g_free(p->sink_factory);
	p->sink_factory = g_strdup(factory);
}

// The media-role choice: the rule, and the probe against whatever server answers.
const char *player_test_media_role_for(const char *default_sink)
{
	return media_role_for(default_sink);
}

const char *player_test_server_media_role(void)
{
	return server_media_role();
}
#endif