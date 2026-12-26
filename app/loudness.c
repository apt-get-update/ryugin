// See loudness.h. ITU-R BS.1770-4: the sound through two filters (as the ear hears it), its
// power, all channels together, in blocks of 400 ms every 100 ms, and the mean of the blocks that are not silence.
#include <gst/gst.h>
#include <math.h>

#include "loudness.h"

typedef struct {
	double b0, b1, b2, a1, a2;
	double z1[8], z2[8]; // a channel each
} Filter;

typedef struct {
	Filter shelf, highpass;
	int rate, channels; // 0 until the first buffer
	double sum;      // of the 100 ms being read
	int n;           // its frames so far
	GArray *power;   // double: each 100 ms
	float peak;
	gint buffers;    // atomic: still alive
	gint64 worked;   // when the last buffer was done
} Meter;

// The standard gives its filters at 48 kHz only; these are the analog ones behind them, for
// any rate (the constants as in libebur128, MIT, Jan Kokemüller).
static void filters(Meter *m)
{
	double k = tan(G_PI * 1681.974450955533 / m->rate), q = 0.7071752369554196;
	double vh = pow(10, 3.999843853973347 / 20), vb = pow(vh, 0.4996667741545416);
	double a0 = 1 + k / q + k * k;
	m->shelf = (Filter){ .b0 = (vh + vb * k / q + k * k) / a0, .b1 = 2 * (k * k - vh) / a0,
		.b2 = (vh - vb * k / q + k * k) / a0, .a1 = 2 * (k * k - 1) / a0, .a2 = (1 - k / q + k * k) / a0 };
	k = tan(G_PI * 38.13547087602444 / m->rate);
	q = 0.5003270373238773;
	a0 = 1 + k / q + k * k;
	m->highpass = (Filter){ .b0 = 1, .b1 = -2, .b2 = 1, .a1 = 2 * (k * k - 1) / a0, .a2 = (1 - k / q + k * k) / a0 };
}

static inline double run(Filter *f, int c, double x)
{
	double y = f->b0 * x + f->z1[c];
	f->z1[c] = f->b1 * x - f->a1 * y + f->z2[c];
	f->z2[c] = f->b2 * x - f->a2 * y;
	return y;
}

static void add(Meter *m, const float *s, gsize frames)
{
	for (gsize i = 0; i < frames; i++) {
		for (int c = 0; c < m->channels; c++, s++) {
			double y = run(&m->highpass, c, run(&m->shelf, c, *s));
			m->sum += y * y;
			m->peak = MAX(m->peak, fabsf(*s));
		}
		if (++m->n == m->rate / 10) {
			double p = m->sum / m->n * (m->channels == 1 ? 2 : 1); // mono: heard from both sides
			g_array_append_val(m->power, p);
			m->sum = m->n = 0;
		}
	}
}

// fakesink's handoff, on the thread that decodes: then it rests three times as long as it worked.
static void on_buffer(GstElement *sink, GstBuffer *buf, GstPad *pad, gpointer d)
{
	Meter *m = d;
	GstMapInfo map;
	(void)sink;
	if (!m->rate) {
		GstCaps *caps = gst_pad_get_current_caps(pad);
		gst_structure_get(gst_caps_get_structure(caps, 0), "rate", G_TYPE_INT, &m->rate,
			"channels", G_TYPE_INT, &m->channels, NULL);
		gst_caps_unref(caps);
		filters(m);
	}
	if (gst_buffer_map(buf, &map, GST_MAP_READ)) {
		add(m, (const float *)map.data, map.size / (m->channels * sizeof(float)));
		gst_buffer_unmap(buf, &map);
	}
	g_atomic_int_inc(&m->buffers);
	g_usleep(CLAMP(3 * (g_get_monotonic_time() - m->worked), 0, 100000));
	m->worked = g_get_monotonic_time();
}

static double lufs_of(double power) { return -0.691 + 10 * log10(power); }

// The mean power of the 400 ms blocks louder than gate; 0: none.
static double gated(const GArray *power, double gate)
{
	double sum = 0;
	int n = 0;
	for (guint i = 3; i < power->len; i++) {
		const double *p = &g_array_index(power, double, i - 3);
		double block = (p[0] + p[1] + p[2] + p[3]) / 4;
		if (lufs_of(block) > gate) {
			sum += block;
			n++;
		}
	}
	return n ? sum / n : 0;
}

int loudness_measure(const char *path, double *lufs, double *peak)
{
	gst_init(NULL, NULL);
	GstElement *pipe = gst_parse_launch("uridecodebin3 name=src ! audioconvert ! "
		"audio/x-raw,format=F32LE,channels=[1,8],layout=interleaved ! fakesink name=sink signal-handoffs=true", NULL);
	Meter m = { .power = g_array_new(FALSE, FALSE, sizeof(double)), .worked = g_get_monotonic_time() };
	GstElement *src = gst_bin_get_by_name(GST_BIN(pipe), "src"), *sink = gst_bin_get_by_name(GST_BIN(pipe), "sink");
	char *uri = g_filename_to_uri(path, NULL, NULL);
	g_object_set(src, "uri", uri, NULL);
	g_free(uri);
	g_signal_connect(sink, "handoff", G_CALLBACK(on_buffer), &m);
	GstBus *bus = gst_element_get_bus(pipe);
	gst_element_set_state(pipe, GST_STATE_PLAYING);
	GstMessage *msg;
	gint seen;
	do { // no end, no error and no sound for 10 s: given up
		seen = g_atomic_int_get(&m.buffers);
		msg = gst_bus_timed_pop_filtered(bus, 10 * GST_SECOND, GST_MESSAGE_EOS | GST_MESSAGE_ERROR);
	} while (!msg && g_atomic_int_get(&m.buffers) != seen);
	gst_element_set_state(pipe, GST_STATE_NULL);
	int ok = msg && GST_MESSAGE_TYPE(msg) == GST_MESSAGE_EOS && m.power->len > 3;
	double loud = gated(m.power, -70);
	*lufs = loud > 0 ? lufs_of(gated(m.power, lufs_of(loud) - 10)) : -70;
	*peak = m.peak;
	if (msg)
		gst_message_unref(msg);
	gst_object_unref(bus);
	gst_object_unref(src);
	gst_object_unref(sink);
	gst_object_unref(pipe);
	g_array_unref(m.power);
	return ok && isfinite(*lufs) && isfinite(*peak);
}
