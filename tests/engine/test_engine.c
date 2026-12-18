// Host proof for the plain-C gapless engine (app/player_engine.c). Silent: no
// sound card, no audible output — every render goes to fakesink or wavenc!filesink.
// Built with -DPLAYER_ENGINE_TEST to reach the test seam. See run.sh.
#include <gst/gst.h>
#include <glib.h>
#include <glib/gstdio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "player_engine.h"

// Test seam (defined under PLAYER_ENGINE_TEST in player_engine.c).
GstElement *player_test_playbin(Player *p);
void player_test_set_sink_factory(Player *p, const char *factory);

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
	player_set_uri(p, ua);
	player_set_next_uri(p, ub);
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
	player_set_uri(p, ua);
	player_set_next_uri(p, ub);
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
	player_set_uri(p, ua);
	player_set_next_uri(p, ""); // none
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
	player_set_uri(p, ua);
	player_play(p);
	check(wait_for(&c, pred_playing, WAIT_MS), "A playing");
	check(wait_for(&c, pred_pos_over, WAIT_MS), "A position advanced");
	player_set_uri(p, ub); // replace mid-play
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
	player_set_uri(p, ua);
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
	player_set_uri(p, ua);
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

	if (work) {
		// remove the generated WAVs and the dir
		char path[512];
		const char *names[] = { "A.wav", "B.wav", "out.wav", "long.wav", "cmd.wav" };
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