// Host proof for the plain-C gapless engine (app/player_engine.c). Silent: no
// sound card, no audible output — every render goes to fakesink or wavenc!filesink.
// Built with -DPLAYER_ENGINE_TEST to reach the test seam. See run.sh.
#include <gst/gst.h>
#include <glib.h>
#include <glib/gstdio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#include "loudness.h"
#include "player_engine.h"

// Test seam (defined under PLAYER_ENGINE_TEST in player_engine.c).
GstElement *player_test_playbin(Player *p);
void player_test_set_sink_factory(Player *p, const char *factory);
const char *player_test_media_role_for(const char *default_sink);
const char *player_test_server_media_role(void);

#define RATE 44100
#define SPB 1024 // samples per buffer (generator)
#define WAIT_MS 20000

static int failures = 0;

static void check(int ok, const char *what)
{
	if (ok) {
		printf("  ok   : %s\n", what);
	} else {
		printf("  FAIL : %s\n", what);
		failures++;
	}
}

// --- shared callback context ------------------------------------------------

typedef struct {
	GMutex mutex;
	GCond cond;
	long pos, dur;
	int state, status;
	int got_track;
	char track_uri[512];
	int got_error;
	int state_changes;
} Ctx;

static void ctx_init(Ctx *c)
{
	memset(c, 0, sizeof(*c));
	g_mutex_init(&c->mutex);
	g_cond_init(&c->cond);
	c->state = -1;
	c->status = -1;
}

static void ctx_clear(Ctx *c)
{
	g_mutex_clear(&c->mutex);
	g_cond_clear(&c->cond);
}

static void state_cb(void *ud, long pos, long dur, int state, int status)
{
	Ctx *c = ud;
	g_mutex_lock(&c->mutex);
	c->pos = pos;
	c->dur = dur;
	c->state = state;
	c->status = status;
	c->state_changes++;
	g_cond_broadcast(&c->cond);
	g_mutex_unlock(&c->mutex);
}

static void track_cb(void *ud, const char *uri)
{
	Ctx *c = ud;
	g_mutex_lock(&c->mutex);
	c->got_track = 1;
	g_strlcpy(c->track_uri, uri ? uri : "", sizeof(c->track_uri));
	g_cond_broadcast(&c->cond);
	g_mutex_unlock(&c->mutex);
}

static void error_cb(void *ud, int code, const char *msg)
{
	Ctx *c = ud;
	g_mutex_lock(&c->mutex);
	c->got_error = 1;
	fprintf(stderr, "  engine error %d: %s\n", code, msg ? msg : "");
	g_cond_broadcast(&c->cond);
	g_mutex_unlock(&c->mutex);
}

// Wait until pred(c) holds, on a cond with a deadline. 1 on success, 0 timeout.
static int wait_for(Ctx *c, int (*pred)(Ctx *), int timeout_ms)
{
	gint64 deadline = g_get_monotonic_time() + (gint64)timeout_ms * 1000;
	g_mutex_lock(&c->mutex);
	while (!pred(c)) {
		if (!g_cond_wait_until(&c->cond, &c->mutex, deadline)) {
			g_mutex_unlock(&c->mutex);
			return 0;
		}
	}
	g_mutex_unlock(&c->mutex);
	return 1;
}

static int pred_playing(Ctx *c) { return c->state == PlayerPlaying; }
static int pred_paused(Ctx *c) { return c->state == PlayerPaused; }
static int pred_stopped(Ctx *c) { return c->state == PlayerStopped; }
static int pred_eos(Ctx *c) { return c->status == PlayerEndOfMedia; }
static int pred_track(Ctx *c) { return c->got_track; }
static int pred_pos_over(Ctx *c) { return c->pos > 200; }
static int pred_pos_seek(Ctx *c) { return c->pos >= 1400; }

// --- run a plain pipeline to EOS (generation pipelines, default context) -----

typedef struct {
	GMainLoop *loop;
	int ok;
} EosWatch;

static gboolean eos_bus(GstBus *bus, GstMessage *msg, gpointer d)
{
	EosWatch *w = d;
	(void)bus;
	if (GST_MESSAGE_TYPE(msg) == GST_MESSAGE_EOS) {
		w->ok = 1;
		g_main_loop_quit(w->loop);
	} else if (GST_MESSAGE_TYPE(msg) == GST_MESSAGE_ERROR) {
		w->ok = 0;
		g_main_loop_quit(w->loop);
	}
	return TRUE;
}

static gboolean eos_timeout(gpointer d)
{
	g_main_loop_quit(d);
	return G_SOURCE_REMOVE;
}

static int pipeline_to_eos(GstElement *pipe, int timeout_ms)
{
	EosWatch w = { g_main_loop_new(NULL, FALSE), 0 };
	GstBus *bus = gst_element_get_bus(pipe);
	GSource *watch = gst_bus_create_watch(bus);
	g_source_set_callback(watch, (GSourceFunc)eos_bus, &w, NULL);
	g_source_attach(watch, NULL);
	g_source_unref(watch);
	gst_object_unref(bus);

	GSource *to = g_timeout_source_new(timeout_ms);
	g_source_set_callback(to, eos_timeout, w.loop, NULL);
	g_source_attach(to, NULL);
	g_source_unref(to);

	gst_element_set_state(pipe, GST_STATE_PLAYING);
	g_main_loop_run(w.loop);
	g_source_destroy(to);
	gst_element_set_state(pipe, GST_STATE_NULL);
	g_main_loop_unref(w.loop);
	return w.ok;
}

// --- WAV generation and parsing ---------------------------------------------

// Generate a mono S16LE WAV of exactly num_buffers*SPB samples at freq Hz.
static int make_wav(const char *path, double freq, int num_buffers)
{
	GstElement *pipe = gst_pipeline_new("gen");
	GstElement *src = gst_element_factory_make("audiotestsrc", NULL);
	GstElement *caps = gst_element_factory_make("capsfilter", NULL);
	GstElement *enc = gst_element_factory_make("wavenc", NULL);
	GstElement *sink = gst_element_factory_make("filesink", NULL);
	g_object_set(src, "wave", 0, "freq", freq, "num-buffers", num_buffers,
		"samplesperbuffer", SPB, "is-live", FALSE, NULL);
	GstCaps *c = gst_caps_new_simple("audio/x-raw", "format", G_TYPE_STRING, "S16LE",
		"rate", G_TYPE_INT, RATE, "channels", G_TYPE_INT, 1, NULL);
	g_object_set(caps, "caps", c, NULL);
	gst_caps_unref(c);
	g_object_set(sink, "location", path, "sync", FALSE, "async", FALSE, NULL);
	gst_bin_add_many(GST_BIN(pipe), src, caps, enc, sink, NULL);
	gst_element_link_many(src, caps, enc, sink, NULL);
	int ok = pipeline_to_eos(pipe, WAIT_MS);
	gst_object_unref(pipe);
	return ok;
}

// Parse a WAV: return frame count, or -1. Reads the data chunk size / block align.
static long wav_frames(const char *path)
{
	FILE *f = fopen(path, "rb");
	if (!f)
		return -1;
	unsigned char hdr[12];
	if (fread(hdr, 1, 12, f) != 12 || memcmp(hdr, "RIFF", 4) || memcmp(hdr + 8, "WAVE", 4)) {
		fclose(f);
		return -1;
	}
	int channels = 0, bits = 0;
	long frames = -1;
	unsigned char ch[8];
	while (fread(ch, 1, 8, f) == 8) {
		unsigned long size = ch[4] | (ch[5] << 8) | (ch[6] << 16) | ((unsigned long)ch[7] << 24);
		if (!memcmp(ch, "fmt ", 4)) {
			unsigned char fmt[16];
			if (fread(fmt, 1, 16, f) != 16)
				break;
			channels = fmt[2] | (fmt[3] << 8);
			bits = fmt[14] | (fmt[15] << 8);
			if (size > 16)
				fseek(f, (long)(size - 16), SEEK_CUR);
		} else if (!memcmp(ch, "data", 4)) {
			int align = channels * (bits / 8);
			frames = align ? (long)(size / align) : -1;
			break;
		} else {
			fseek(f, (long)size, SEEK_CUR);
		}
		if (size & 1)
			fseek(f, 1, SEEK_CUR); // chunks are word-aligned
	}
	fclose(f);
	return frames;
}

// --- silent sinks for the engine --------------------------------------------

// A fakesink (sync=false renders as fast as decode allows; sync=true is realtime
// for the command smoke tests). Returns the element with a ref the caller owns.
static GstElement *make_fakesink(int sync)
{
	GstElement *s = gst_element_factory_make("fakesink", "test-sink");
	gst_object_ref_sink(s);
	g_object_set(s, "sync", sync, "async", FALSE, NULL);
	return s;
}

// audioconvert!audioresample!capsfilter!wavenc!filesink in a bin with a ghost
// sink pad, so playbin can render to a WAV file. Caps fixed to the input format
// so no resampling changes the sample count. Caller owns the ref.
static GstElement *make_render_bin(const char *path)
{
	GstElement *bin = gst_bin_new("render-bin");
	GstElement *conv = gst_element_factory_make("audioconvert", NULL);
	GstElement *res = gst_element_factory_make("audioresample", NULL);
	GstElement *caps = gst_element_factory_make("capsfilter", NULL);
	GstElement *enc = gst_element_factory_make("wavenc", NULL);
	GstElement *sink = gst_element_factory_make("filesink", NULL);
	GstCaps *c = gst_caps_new_simple("audio/x-raw", "format", G_TYPE_STRING, "S16LE",
		"rate", G_TYPE_INT, RATE, "channels", G_TYPE_INT, 1, NULL);
	g_object_set(caps, "caps", c, NULL);
	gst_caps_unref(c);
	g_object_set(sink, "location", path, "sync", FALSE, "async", FALSE, NULL);
	gst_bin_add_many(GST_BIN(bin), conv, res, caps, enc, sink, NULL);
	gst_element_link_many(conv, res, caps, enc, sink, NULL);
	GstPad *pad = gst_element_get_static_pad(conv, "sink");
	gst_element_add_pad(bin, gst_ghost_pad_new("sink", pad));
	gst_object_unref(pad);
	gst_object_ref_sink(bin);
	return bin;
}

// Set the engine's audio-sink to a caller-owned element (test thread, before play).
static void set_sink(Player *p, GstElement *sink)
{
	g_object_set(player_test_playbin(p), "audio-sink", sink, NULL);
	gst_object_unref(sink); // playbin took its own ref
}

static char *uri_for(const char *path)
{
	return g_strdup_printf("file://%s", path);
}

// --- pad probe: record running time -----------------------------------------
//
// playbin3 starts each URI's raw PTS at 0 and carries the splice in the SEGMENT
// base (verified: at the swap the new segment base == the outgoing stream's end).
// So continuity lives in the RUNNING TIME (segment-adjusted PTS), not raw PTS.
// We probe buffers + downstream segment events and record running time.

typedef struct {
	GMutex mutex;
	GstSegment seg;
	GArray *rt;  // gint64 running time
	GArray *dur; // gint64 buffer duration
} PtsLog;

static GstPadProbeReturn pts_probe(GstPad *pad, GstPadProbeInfo *info, gpointer d)
{
	PtsLog *log = d;
	(void)pad;
	if (GST_PAD_PROBE_INFO_TYPE(info) & GST_PAD_PROBE_TYPE_EVENT_DOWNSTREAM) {
		GstEvent *e = GST_PAD_PROBE_INFO_EVENT(info);
		if (GST_EVENT_TYPE(e) == GST_EVENT_SEGMENT) {
			const GstSegment *s;
			gst_event_parse_segment(e, &s);
			g_mutex_lock(&log->mutex);
			gst_segment_copy_into(s, &log->seg);
			g_mutex_unlock(&log->mutex);
		}
		return GST_PAD_PROBE_OK;
	}
	GstBuffer *buf = GST_PAD_PROBE_INFO_BUFFER(info);
	if (!buf)
		return GST_PAD_PROBE_OK;
	g_mutex_lock(&log->mutex);
	gint64 rt = gst_segment_to_running_time(&log->seg, GST_FORMAT_TIME, GST_BUFFER_PTS(buf));
	gint64 dur = GST_BUFFER_DURATION(buf);
	g_array_append_val(log->rt, rt);
	g_array_append_val(log->dur, dur);
	g_mutex_unlock(&log->mutex);
	return GST_PAD_PROBE_OK;
}

// --- the proofs -------------------------------------------------------------

// 1. Sample-accurate splice: A then B gapless, output frames == A + B.
static void test_splice(const char *dir)
{
	printf("[1] sample-accurate splice (wavenc!filesink)\n");
	char a[256], b[256], out[256];
	g_snprintf(a, sizeof a, "%s/A.wav", dir);
	g_snprintf(b, sizeof b, "%s/B.wav", dir);
	g_snprintf(out, sizeof out, "%s/out.wav", dir);
	check(make_wav(a, 440.0, 100), "generate A (100 buffers)");
	check(make_wav(b, 880.0, 50), "generate B (50 buffers)");
	long fa = wav_frames(a), fb = wav_frames(b);
	check(fa == 100 * SPB, "A frames == 100*1024");
	check(fb == 50 * SPB, "B frames == 50*1024");

	Ctx c;
	ctx_init(&c);
	Player *p = player_new(state_cb, track_cb, error_cb, &c);
	set_sink(p, make_render_bin(out));
	char *ua = uri_for(a), *ub = uri_for(b);
	player_set_uri(p, ua, 0);
	player_set_next_uri(p, ub, 0);
	player_play(p);
	check(wait_for(&c, pred_track, WAIT_MS), "track callback fired (splice)");
	check(wait_for(&c, pred_eos, WAIT_MS), "reached EndOfMedia after B");
	check(!c.got_error, "no engine error");
	player_stop(p);
	player_free(p);

	long fo = wav_frames(out);
	printf("  frames: A=%ld B=%ld out=%ld (expect %ld)\n", fa, fb, fo, fa + fb);
	check(fo == fa + fb, "output frames == A + B (no gap, no overlap)");
	g_free(ua);
	g_free(ub);
	ctx_clear(&c);
}

// 2. fakesink + pad probe: running time continuous across the swap.
static void test_pts(const char *dir)
{
	printf("[2] running-time continuity across swap (fakesink + pad probe)\n");
	char a[256], b[256];
	g_snprintf(a, sizeof a, "%s/A.wav", dir);
	g_snprintf(b, sizeof b, "%s/B.wav", dir);

	PtsLog log = {
		.rt = g_array_new(FALSE, FALSE, sizeof(gint64)),
		.dur = g_array_new(FALSE, FALSE, sizeof(gint64)),
	};
	g_mutex_init(&log.mutex);
	gst_segment_init(&log.seg, GST_FORMAT_TIME);

	Ctx c;
	ctx_init(&c);
	Player *p = player_new(state_cb, track_cb, error_cb, &c);
	GstElement *sink = make_fakesink(0);
	GstPad *pad = gst_element_get_static_pad(sink, "sink");
	gst_pad_add_probe(pad, GST_PAD_PROBE_TYPE_BUFFER | GST_PAD_PROBE_TYPE_EVENT_DOWNSTREAM,
		pts_probe, &log, NULL);
	set_sink(p, sink);
	gst_object_unref(pad);

	char *ua = uri_for(a), *ub = uri_for(b);
	player_set_uri(p, ua, 0);
	player_set_next_uri(p, ub, 0);
	player_play(p);
	check(wait_for(&c, pred_track, WAIT_MS), "track callback fired (splice)");
	check(wait_for(&c, pred_eos, WAIT_MS), "reached EndOfMedia");
	player_stop(p);
	player_free(p);

	g_mutex_lock(&log.mutex);
	gint64 max_gap = 0, prev = -1, first_dur = 0, span = 0;
	int monotonic = 1;
	for (guint i = 0; i < log.rt->len; i++) {
		gint64 rt = g_array_index(log.rt, gint64, i);
		gint64 dur = g_array_index(log.dur, gint64, i);
		if (i == 0)
			first_dur = dur;
		if (prev >= 0) {
			gint64 gap = rt - prev;
			if (gap <= 0)
				monotonic = 0;
			if (gap > max_gap)
				max_gap = gap;
		}
		prev = rt;
		span = rt + dur; // last running-time end
	}
	guint n = log.rt->len;
	g_mutex_unlock(&log.mutex);
	// The decoded buffer period (wavparse emits 2048-sample buffers here), not
	// the generator's SPB. A gapless splice adds no gap beyond one buffer period.
	gint64 expect_ns = (gint64)(100 + 50) * SPB * GST_SECOND / RATE;
	printf("  buffers=%u max rt gap=%" G_GINT64_FORMAT " ns (buffer=%" G_GINT64_FORMAT
		" ns) span=%" G_GINT64_FORMAT " ns (expect ~%" G_GINT64_FORMAT ")\n",
		n, max_gap, first_dur, span, expect_ns);
	check(n > 0, "probe saw buffers");
	check(monotonic, "running time strictly increasing");
	check(first_dur > 0 && max_gap <= first_dur * 2, "no gap > 2 buffer periods across the swap");
	check(span > expect_ns - first_dur * 2 && span < expect_ns + first_dur * 2,
		"running-time span == A + B duration");
	g_array_unref(log.rt);
	g_array_unref(log.dur);
	g_mutex_clear(&log.mutex);
	g_free(ua);
	g_free(ub);
	ctx_clear(&c);
}

// 3a. EOS only when next_uri empty.
static void test_eos_empty(const char *dir)
{
	printf("[3a] EOS only when next_uri empty\n");
	char a[256];
	g_snprintf(a, sizeof a, "%s/A.wav", dir);
	Ctx c;
	ctx_init(&c);
	Player *p = player_new(state_cb, track_cb, error_cb, &c);
	set_sink(p, make_fakesink(0));
	char *ua = uri_for(a);
	player_set_uri(p, ua, 0);
	player_set_next_uri(p, "", 0); // none
	player_play(p);
	check(wait_for(&c, pred_eos, WAIT_MS), "EndOfMedia at end of A");
	check(!c.got_track, "no track callback (no next)");
	player_free(p);
	g_free(ua);
	ctx_clear(&c);
}

// 3b. set_uri mid-play replaces cleanly (realtime fakesink).
static void test_replace(const char *dir)
{
	printf("[3b] set_uri mid-play replaces cleanly\n");
	char a[256], b[256];
	g_snprintf(a, sizeof a, "%s/long.wav", dir);
	g_snprintf(b, sizeof b, "%s/B.wav", dir);
	check(make_wav(a, 440.0, 80), "generate long A (~1.9 s)"); // 80*1024/44100 ~ 1.86 s
	Ctx c;
	ctx_init(&c);
	Player *p = player_new(state_cb, track_cb, error_cb, &c);
	set_sink(p, make_fakesink(1)); // sync=true: realtime, so we can replace mid-play
	char *ua = uri_for(a), *ub = uri_for(b);
	player_set_uri(p, ua, 0);
	player_play(p);
	check(wait_for(&c, pred_playing, WAIT_MS), "A playing");
	check(wait_for(&c, pred_pos_over, WAIT_MS), "A position advanced");
	player_set_uri(p, ub, 0); // replace mid-play
	check(wait_for(&c, pred_eos, WAIT_MS), "B played to EndOfMedia after replace");
	check(!c.got_track, "manual replace is not a gapless track event");
	check(!c.got_error, "no engine error on replace");
	player_free(p);
	g_free(ua);
	g_free(ub);
	ctx_clear(&c);
}

// 3c. seek / pause / resume / stop smoke (realtime fakesink).
static void test_commands(const char *dir)
{
	printf("[3c] seek / pause / resume / stop smoke\n");
	char a[256];
	g_snprintf(a, sizeof a, "%s/cmd.wav", dir);
	check(make_wav(a, 440.0, 130), "generate A (~3 s)"); // 130*1024/44100 ~ 3.0 s
	Ctx c;
	ctx_init(&c);
	Player *p = player_new(state_cb, track_cb, error_cb, &c);
	set_sink(p, make_fakesink(1));
	char *ua = uri_for(a);
	player_set_uri(p, ua, 0);
	player_play(p);
	check(wait_for(&c, pred_playing, WAIT_MS), "playing");
	check(wait_for(&c, pred_pos_over, WAIT_MS), "position advanced");
	player_pause(p);
	check(wait_for(&c, pred_paused, WAIT_MS), "paused");
	player_play(p);
	check(wait_for(&c, pred_playing, WAIT_MS), "resumed");
	player_seek(p, 1500);
	check(wait_for(&c, pred_pos_seek, WAIT_MS), "seek to 1.5 s took effect");
	player_stop(p);
	check(wait_for(&c, pred_stopped, WAIT_MS), "stopped");
	check(!c.got_error, "no engine error");
	player_free(p);
	g_free(ua);
	ctx_clear(&c);
}

// 5. device recreate: the sink-swap path runs repeatedly, no leak/stall.
static void test_device(const char *dir)
{
	printf("[5] device recreate (sink swap path, fakesink stand-in)\n");
	char a[256];
	g_snprintf(a, sizeof a, "%s/A.wav", dir);
	Ctx c;
	ctx_init(&c);
	Player *p = player_new(state_cb, track_cb, error_cb, &c);
	player_test_set_sink_factory(p, "fakesink"); // recreate path without a sound server
	set_sink(p, make_fakesink(0));
	char *ua = uri_for(a);
	player_set_uri(p, ua, 0);
	player_play(p);
	check(wait_for(&c, pred_playing, WAIT_MS), "playing");
	for (int i = 0; i < 5; i++) {
		player_set_device(p, i % 2 ? "" : "test-device"); // recreate + swap mid-play
	}
	check(wait_for(&c, pred_eos, WAIT_MS), "still reached EndOfMedia after 5 recreates (no stall)");
	check(!c.got_error, "no engine error on recreate");
	player_free(p);
	g_free(ua);
	ctx_clear(&c);
}

// --- [6] even volume: each song at its own gain, from its first sample to its last ---

// A mono S16 FLAC of num_buffers*SPB samples, 440 Hz. A square's samples are all +-vol: they
// tell the gain one by one. tag: a ReplayGain tag in dB, which must change nothing; 0 = none.
static int gen_flac(const char *path, const char *wave, double freq, double vol, int num_buffers, double tag)
{
	char *desc = g_strdup_printf("audiotestsrc wave=%s freq=%f volume=%f num-buffers=%d samplesperbuffer=%d ! "
		"audio/x-raw,format=S16LE,rate=%d,channels=1 ! flacenc name=enc ! filesink location=%s",
		wave, freq, vol, num_buffers, SPB, RATE, path);
	GstElement *pipe = gst_parse_launch(desc, NULL);
	g_free(desc);
	if (tag != 0) {
		GstElement *enc = gst_bin_get_by_name(GST_BIN(pipe), "enc");
		gst_tag_setter_add_tags(GST_TAG_SETTER(enc), GST_TAG_MERGE_REPLACE, GST_TAG_TRACK_GAIN, tag,
			GST_TAG_ALBUM_GAIN, tag, GST_TAG_TRACK_PEAK, 1.0, GST_TAG_ALBUM_PEAK, 1.0, NULL);
		gst_object_unref(enc);
	}
	int ok = pipeline_to_eos(pipe, WAIT_MS);
	gst_object_unref(pipe);
	return ok;
}

// The n samples from frame from on, of a mono S16 WAV with a 44-byte header. Freed by the caller.
static int16_t *samples(const char *path, long from, long n)
{
	int16_t *s = g_new0(int16_t, n);
	FILE *f = fopen(path, "rb");
	if (!f || fseek(f, 44 + from * 2, SEEK_SET) || fread(s, 2, n, f) != (size_t)n)
		s[0] = 1; // no silence, no match
	if (f)
		fclose(f);
	return s;
}

static int same_samples(const char *a, const char *b, long from_b, long n)
{
	int16_t *x = samples(a, 0, n), *y = samples(b, from_b, n);
	int same = memcmp(x, y, n * 2) == 0;
	g_free(x);
	g_free(y);
	return same;
}

// The quietest and the loudest sample (of a square: the same) in a WAV's frames [from, from+n).
static void range(const char *path, long from, long n, int *lo, int *hi)
{
	int16_t *s = samples(path, from, n);
	*lo = 40000;
	*hi = 0;
	for (long i = 0; i < n; i++) {
		*lo = MIN(*lo, abs(s[i]));
		*hi = MAX(*hi, abs(s[i]));
	}
	g_free(s);
}

static int all_at(const char *path, long from, long n, double want)
{
	int lo, hi;
	range(path, from, n, &lo, &hi);
	printf("  samples %d to %d (expect %.0f)\n", lo, hi, want);
	return fabs(lo - want) <= 2 && fabs(hi - want) <= 2;
}

// The gain the app gives the song (loudness.go: to -18 LUFS, its peak not over full scale).
static double even(const char *path)
{
	double lufs, peak;
	check(loudness_measure(path, &lufs, &peak), "measured");
	double gain = MIN(-18 - lufs, -20 * log10(peak));
	printf("  %.2f LUFS, peak %.3f: gain %.2f dB\n", lufs, peak, gain);
	return gain;
}

// Play A then B with their gains into a WAV; the rendered frame count.
static long rg_run(const char *a, const char *b, const char *out, int on, double ga, double gb)
{
	Ctx c;
	ctx_init(&c);
	Player *p = player_new(state_cb, track_cb, error_cb, &c);
	set_sink(p, make_render_bin(out));
	char *ua = uri_for(a), *ub = uri_for(b);
	player_set_rg(p, on, ga);
	player_set_uri(p, ua, ga);
	player_set_next_uri(p, ub, gb);
	player_play(p);
	check(wait_for(&c, pred_track, WAIT_MS), "track callback fired (even volume)");
	check(wait_for(&c, pred_eos, WAIT_MS), "reached EndOfMedia (even volume)");
	check(!c.got_error, "no engine error (even volume)");
	player_stop(p);
	player_free(p);
	g_free(ua);
	g_free(ub);
	ctx_clear(&c);
	return wav_frames(out);
}

static void test_rg(const char *dir)
{
	printf("[6] even volume: each song at its own gain, switched at the splice\n");
	char a[512], b[512], t[512], wa[512], wb[512], out[512];
	snprintf(a, sizeof a, "%s/loud.flac", dir);
	snprintf(b, sizeof b, "%s/quiet.flac", dir);
	snprintf(t, sizeof t, "%s/ticks.flac", dir);
	snprintf(wa, sizeof wa, "%s/A.wav", dir);
	snprintf(wb, sizeof wb, "%s/B.wav", dir);
	snprintf(out, sizeof out, "%s/rgout.wav", dir);
	const int nb = 44; // ~1 s each
	const long n = (long)nb * SPB;
	check(gen_flac(a, "square", 440, 0.8, nb, -12), "generate a loud song, with a wrong tag");
	check(gen_flac(b, "square", 440, 0.08, nb, 0), "generate a song 20 dB under, with no tag");
	check(gen_flac(t, "ticks sine-periods-per-tick=1", 440, 0.9, 4 * nb, 0), "generate a quiet song with high peaks");

	check(rg_run(wa, wb, out, 0, -9, -3) == 150 * SPB, "off: gapless frames preserved");
	check(same_samples(wa, out, 0, 100 * SPB) && same_samples(wb, out, 100 * SPB, 50 * SPB),
	      "off: every sample as in the files");

	double ga = even(a), gb = even(b), full = 32767;
	check(fabs(gb - ga - 20) < 0.1, "the quiet song gets 20 dB more");
	check(rg_run(a, b, out, 1, ga, gb) == 2 * n, "loud, quiet: gapless frames preserved");
	check(all_at(out, 0, n, full * 0.8 * pow(10, ga / 20)), "the loud song at its gain, to its last sample");
	check(all_at(out, n, n, full * 0.8 * pow(10, ga / 20)), "the quiet one as loud, from its first sample");
	check(rg_run(b, a, out, 1, gb, ga) == 2 * n, "quiet, loud: gapless frames preserved");
	check(all_at(out, 0, 2 * n, full * 0.8 * pow(10, ga / 20)), "the same the other way round");

	double gt = even(t), lufs, peak;
	int lo, hi;
	check(loudness_measure(t, &lufs, &peak) && lufs + gt < -20, "high peaks: left under the others");
	rg_run(t, a, out, 1, gt, ga);
	range(out, 0, 4 * n, &lo, &hi);
	printf("  highest sample %d\n", hi);
	check(hi > 32000 && hi <= 32767, "high peaks: up to full scale, not over");
}

// --- [6b] even volume, live: what the sink gets while the song plays ---

typedef struct {
	gint level; // atomic: the highest sample of the last buffer
} Level;

static GstPadProbeReturn level_probe(GstPad *pad, GstPadProbeInfo *info, gpointer d)
{
	Level *l = d;
	GstMapInfo map;
	int hi = 0;
	(void)pad;
	if (gst_buffer_map(GST_PAD_PROBE_INFO_BUFFER(info), &map, GST_MAP_READ)) {
		const int16_t *s = (const int16_t *)map.data;
		for (gsize i = 0; i < map.size / 2; i++)
			hi = MAX(hi, abs(s[i]));
		gst_buffer_unmap(GST_PAD_PROBE_INFO_BUFFER(info), &map);
	}
	g_atomic_int_set(&l->level, hi);
	return GST_PAD_PROBE_OK;
}

static int heard(Level *l, double want)
{
	for (int i = 0; i < 100; i++) { // 5 s
		if (fabs(g_atomic_int_get(&l->level) - want) <= 2)
			return 1;
		g_usleep(50000);
	}
	printf("  heard %d (expect %.0f)\n", g_atomic_int_get(&l->level), want);
	return 0;
}

static long pos_of(Ctx *c)
{
	g_mutex_lock(&c->mutex);
	long pos = c->pos;
	g_mutex_unlock(&c->mutex);
	return pos;
}

static void test_rg_live(const char *dir)
{
	printf("[6b] even volume switched, and its gain changed, while a song plays\n");
	char a[512];
	snprintf(a, sizeof a, "%s/long.flac", dir);
	check(gen_flac(a, "square", 440, 0.5, 430, 0), "generate a song of 10 s");
	Ctx c;
	ctx_init(&c);
	Player *p = player_new(state_cb, track_cb, error_cb, &c);
	GstElement *sink = gst_parse_bin_from_description(
		"audioconvert ! audio/x-raw,format=S16LE ! fakesink name=f sync=true", TRUE, NULL);
	gst_object_ref_sink(sink);
	GstElement *f = gst_bin_get_by_name(GST_BIN(sink), "f");
	GstPad *pad = gst_element_get_static_pad(f, "sink");
	Level l = { 0 };
	gst_pad_add_probe(pad, GST_PAD_PROBE_TYPE_BUFFER, level_probe, &l, NULL);
	gst_object_unref(pad);
	gst_object_unref(f);
	set_sink(p, sink);
	char *ua = uri_for(a);
	const double full = 0.5 * 32767;
	player_set_rg(p, 0, -6);
	player_set_uri(p, ua, -6);
	check(heard(&l, full), "off: as in the file");
	check(wait_for(&c, pred_pos_over, WAIT_MS), "position advanced");
	long before = pos_of(&c);
	player_set_rg(p, 1, -6);
	check(heard(&l, full * pow(10, -6.0 / 20)), "switched on in the song: heard at once");
	g_usleep(300000);
	check(pos_of(&c) >= before, "and the song goes on from there");
	player_set_rg(p, 1, -12);
	check(heard(&l, full * pow(10, -12.0 / 20)), "another gain: heard at once");
	player_seek(p, 3000);
	g_usleep(300000);
	check(heard(&l, full * pow(10, -12.0 / 20)), "the same after a seek");
	player_stop(p);
	player_play(p);
	check(wait_for(&c, pred_playing, WAIT_MS) && heard(&l, full * pow(10, -12.0 / 20)), "and after stop and play");
	player_set_rg(p, 0, -12);
	check(heard(&l, full), "switched off: as in the file");
	player_pause(p);
	check(wait_for(&c, pred_paused, WAIT_MS), "paused");
	player_set_rg(p, 1, -6);
	g_usleep(500000);
	check(pred_paused(&c), "switched on while paused: still paused");
	player_play(p);
	check(wait_for(&c, pred_playing, WAIT_MS) && heard(&l, full * pow(10, -6.0 / 20)), "and heard on play");
	check(!c.got_error, "no engine error");
	player_free(p);
	g_free(ua);
	ctx_clear(&c);
}

// 8. The measurement itself, against what the standard says of a sine: at 997 Hz, both
// channels at -23 dBFS are -23 LUFS.
static void test_loudness(const char *dir)
{
	printf("[8] loudness\n");
	char a[512];
	double lufs = 0, peak = 0;
	snprintf(a, sizeof a, "%s/sine.flac", dir);
	check(gen_flac(a, "sine", 997, pow(10, -23.0 / 20), 130, 9), "generate a sine at -23 dBFS");
	check(loudness_measure(a, &lufs, &peak) && fabs(lufs + 23) < 0.1 && fabs(peak - 0.0708) < 0.001,
	      "-23 LUFS, and its peak");
	GstElement *pipe = gst_parse_launch("audiotestsrc freq=997 volume=0.0708 num-buffers=130 ! audio/x-raw,format=S16LE,"
		"rate=44100,channels=6,channel-mask=(bitmask)0x3f ! wavenc ! filesink name=f", NULL);
	GstElement *f = gst_bin_get_by_name(GST_BIN(pipe), "f");
	g_object_set(f, "location", a, NULL);
	gst_object_unref(f);
	check(pipeline_to_eos(pipe, WAIT_MS) && loudness_measure(a, &lufs, &peak) && fabs(lufs + 18.2) < 0.1 &&
	      fabs(peak - 0.0708) < 0.001, "the same in 6 channels: three times the power, the same peak");
	gst_object_unref(pipe);
	check(gen_flac(a, "silence", 440, 1, 130, 0) && loudness_measure(a, &lufs, &peak) && lufs == -70 && peak == 0,
	      "silence: -70");
	check(!loudness_measure("/nonexistent", &lufs, &peak), "no file: said");
	check(g_file_set_contents(a, "no song", -1, NULL) && !loudness_measure(a, &lufs, &peak), "no song: said");
}

// 7. The media role follows the phone's volume slider: stock PulseAudio moves only
// x-maemo (its droid sinks are sink.*); Tenrai's PipeWire (droid-sink) and anything
// unknown keep music. No server at all: music, within the probe's 1 s bound.
static void test_media_role(void)
{
	printf("[7] media role per sound server\n");
	check(strcmp(player_test_media_role_for("sink.deep_buffer"), "x-maemo") == 0,
	      "stock PulseAudio deep_buffer -> x-maemo");
	check(strcmp(player_test_media_role_for("sink.primary_output"), "x-maemo") == 0,
	      "stock PulseAudio primary_output -> x-maemo");
	check(strcmp(player_test_media_role_for("droid-sink"), "music") == 0,
	      "Tenrai droid-sink -> music");
	check(strcmp(player_test_media_role_for("alsa_output.pci-0000_00_1f.3.analog-stereo"),
	             "music") == 0, "desktop sink -> music");
	check(strcmp(player_test_media_role_for(""), "music") == 0, "empty name -> music");
	check(strcmp(player_test_media_role_for(NULL), "music") == 0, "no default sink -> music");

	char *old = g_strdup(g_getenv("PULSE_SERVER"));
	g_setenv("PULSE_SERVER", "unix:/nonexistent/ryugin-test-native", TRUE);
	gint64 t0 = g_get_monotonic_time();
	const char *role = player_test_server_media_role();
	gint64 ms = (g_get_monotonic_time() - t0) / 1000;
	check(strcmp(role, "music") == 0, "no sound server -> music");
	check(ms < 1500, "no sound server: answered within the 1 s bound");
	if (old)
		g_setenv("PULSE_SERVER", old, TRUE);
	else
		g_unsetenv("PULSE_SERVER");
	g_free(old);
}

int main(int argc, char **argv)
{
	gst_init(NULL, NULL);
	const char *dir = g_get_tmp_dir();
	char *work = g_dir_make_tmp("ryugin-engine-XXXXXX", NULL);
	if (work)
		dir = work;
	(void)argc;
	(void)argv;

	test_splice(dir);
	test_pts(dir);
	test_eos_empty(dir);
	test_replace(dir);
	test_commands(dir);
	test_device(dir);
	test_rg(dir);
	test_rg_live(dir);
	test_media_role();
	test_loudness(dir);

	if (work && !getenv("RYUGIN_TEST_KEEP")) {
		// remove the generated WAVs and the dir
		char path[512];
		const char *names[] = { "A.wav", "B.wav", "out.wav", "long.wav", "cmd.wav",
			"loud.flac", "quiet.flac", "ticks.flac", "long.flac", "sine.flac", "rgout.wav" };
		for (guint i = 0; i < G_N_ELEMENTS(names); i++) {
			g_snprintf(path, sizeof path, "%s/%s", work, names[i]);
			g_remove(path);
		}
		g_rmdir(work);
		g_free(work);
	}

	if (failures) {
		printf("RESULT : %d check(s) FAILED\n", failures);
		return 1;
	}
	printf("RESULT : all checks passed\n");
	return 0;
}