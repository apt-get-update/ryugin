// A song's loudness, measured once (loudness.go keeps it). Plain C, no thread of its own.
#ifndef LOUDNESS_H
#define LOUDNESS_H

// The whole file: its integrated loudness (LUFS, ITU-R BS.1770: what EBU R128 uses; -70 for
// silence) and its highest sample (1.0 = full scale). Blocks until read, at a quarter of one
// core at most, so the song playing is never disturbed. 0: no song, or broken.
int loudness_measure(const char *path, double *lufs, double *peak);

#endif
