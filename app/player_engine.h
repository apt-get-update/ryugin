// Plain-C GStreamer playbin3 gapless engine, on the desktop and the phone.
// No Qt, no QObject, no moc: the Go bridge (player_engine.go) calls this through
// cgo. playbin3 does the decode/format/device work; we only steer it.
//
// Threading: the engine owns one GMainLoop on its own GThread. Every callback
// (state/track/error) fires on that loop thread, never on GStreamer's streaming
// thread. about-to-finish is the one streaming-thread handler: it sets the next
// uri in pure C and posts an idle to the loop to fire the track callback.
#ifndef PLAYER_ENGINE_H
#define PLAYER_ENGINE_H

#ifdef __cplusplus
extern "C" {
#endif

// PlaybackState. Matches QMediaPlayer (miqt qt6/multimedia/gen_qmediaplayer.go).
enum {
	PlayerStopped = 0,
	PlayerPlaying = 1,
	PlayerPaused  = 2
};

// MediaStatus. Matches QMediaPlayer. Qt keeps a StalledMedia=3 slot between
// Loaded and Buffering, so the verified ints are Buffering=4, Buffered=5,
// EndOfMedia=6, Invalid=7 (not the 3/4/5/6 shorthand).
enum {
	PlayerNoMedia    = 0,
	PlayerLoading    = 1,
	PlayerLoaded     = 2,
	PlayerBuffering  = 4,
	PlayerBuffered   = 5,
	PlayerEndOfMedia = 6,
	PlayerInvalid    = 7
};

typedef struct Player Player; // opaque: owns playbin3 + a dedicated GMainLoop thread

typedef void (*PlayerStateFn)(void *ud, long pos_ms, long dur_ms, int state, int status);
typedef void (*PlayerTrackFn)(void *ud, const char *new_uri); // gapless splice happened
typedef void (*PlayerErrorFn)(void *ud, int code, const char *msg);

// ReplayGain modes for player_set_uri / player_set_next_uri / player_set_rg.
enum {
	PlayerRgOff   = 0, // no gain: the filter is not in the pipeline
	PlayerRgTrack = 1, // the stream's track gain (R128 album gain when tagged)
	PlayerRgAlbum = 2  // the stream's album gain
};

Player *player_new(PlayerStateFn, PlayerTrackFn, PlayerErrorFn, void *ud);
void player_free(Player *);                          // quit loop, join thread, unref all, 0 leaks
void player_set_uri(Player *, const char *uri, int rg);      // new song: stop, set, async preroll
void player_set_next_uri(Player *, const char *uri, int rg); // cached for about-to-finish; ""=none
void player_set_rg(Player *, int rg, double preamp); // live: mode + pre-amp (dB) on the current song
void player_play(Player *);
void player_pause(Player *);
void player_stop(Player *);
void player_seek(Player *, long ms);
void player_set_device(Player *, const char *sink_name); // ""=default; recreate the sink

#ifdef __cplusplus
}
#endif

#endif