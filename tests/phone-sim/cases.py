"""Ryūgin on Tenrai's fake phone: the cases of tests/phone-sim.sh, run in Tenrai's sandbox.

"sim" is Tenrai's test/phone-sim/run.py: ph, a phone just started, and its checks. The mock
Navidrome's random songs are always s0, s1, s2 in this order; a song's level at the HAL tells
which one is heard. A gap shorter than 0.1 to 0.2 s does not show there (tests/engine proves the
splice to the sample).
"""
import os
import socket
import time

import dbus
from sim import FIRST, IHF, LINEOUT, Failed, wait

NAME = "org.mpris.MediaPlayer2.ryugin"
PATH = "/org/mpris/MediaPlayer2"
PLAYER = "org.mpris.MediaPlayer2.Player"
SONGS = {"Blink": 0, "Creek": -6, "Feel": -12}      # s0, s1, s2: dB under the simulator's TONE
SOUND = r"hal level \d+ -\d?\d\."                   # a level the HAL logged that is no silence
QUIET = r"hal level \d+ -1\d\d\."


class Ryugin:
    """The program, connected to the mock Navidrome, driven over MPRIS."""

    def __init__(self, ph, conf="", levels=None, **files):
        """files: another sound for a song (s0="untabled"), or none (s1=None: a 404).
        conf: settings added to ryugin.conf; levels: as SONGS, for other sounds."""
        self.ph = ph
        self.levels = levels or SONGS
        os.makedirs(ph.dir + "/audio")
        for song, name in {"s0": "s0", "s1": "s1", "s2": "s2", **files}.items():
            if name:
                os.symlink("/app/audio/%s.flac" % name, "%s/audio/%s.flac" % (ph.dir, song))
        ph.spawn("mock", "/app/mock", "-audio", ph.dir + "/audio", "-seconds", "60")
        with socket.socket() as s:
            wait("the mock Navidrome", lambda: s.connect_ex(("127.0.0.1", 4533)) == 0)
        os.makedirs(ph.dir + "/cfg/ryugin")
        with open(ph.dir + "/cfg/ryugin/ryugin.conf", "w", encoding="utf-8") as f:
            f.write("[server]\nurl=http://127.0.0.1:4533\nuser=u\ntoken=t\nsalt=s\n" + conf)
        self.launch()

    def launch(self):
        # One GStreamer registry for all the cases: making it takes seconds.
        self.ph.spawn("ryugin", "/app/ryugin", HOME=self.ph.dir, QT_QPA_PLATFORM="offscreen",
                      GST_REGISTRY="/sim/gstreamer.bin")
        self.bus = dbus.bus.BusConnection(self.ph.env["DBUS_SESSION_BUS_ADDRESS"])
        wait("Ryūgin on the bus", lambda: self.bus.name_has_owner(NAME), 30)

    def get(self, prop):
        return self.bus.call_blocking(NAME, PATH, dbus.PROPERTIES_IFACE, "Get", "ss",
                                      (PLAYER, prop), timeout=5)

    def do(self, method):
        self.bus.call_blocking(NAME, PATH, PLAYER, method, "", (), timeout=5)

    def seek(self, seconds):
        self.bus.call_blocking(NAME, PATH, PLAYER, "SetPosition", "ox",
                               ("/track", seconds * 1000000), timeout=5)

    def title(self):
        return self.get("Metadata").get("xesam:title")

    def position(self):
        return self.get("Position") / 1e6

    def now(self):
        return "%s %s at %.1f s, %s" % (self.get("PlaybackStatus"), self.title(), self.position(),
                                        self.ph.hal()["outs"])

    def shows(self, status):
        wait(status, lambda: self.get("PlaybackStatus") == status, now=self.now)

    def plays(self, song="Blink", device="speaker", db=IHF[FIRST]):
        """MPRIS says this song plays, and it is the one heard."""
        wait(song + " playing", lambda: self.get("PlaybackStatus") == "Playing" and
             self.title() == song, now=self.now)
        self.ph.heard(device, db + self.levels[song])

    def reaches(self, seconds):
        wait("position %d s" % seconds, lambda: seconds <= self.position() < seconds + 5, now=self.now)

    def start(self):
        self.do("Play")
        self.plays()
        return self


def play(ph):
    """Play: the first song on the speaker, and the volume keys move it"""
    r = Ryugin(ph).start()
    for n in (6, 11, 1):
        ph.step(n)
        r.plays(db=IHF[n])
    ph.step(0)
    ph.silent()


def pause(ph):
    """pause, resume where it was, stop, play from the start"""
    r = Ryugin(ph).start()
    r.reaches(2)
    r.do("Pause")
    r.shows("Paused")
    ph.silent()
    at = r.position()
    r.do("Play")
    r.plays()
    if not at <= r.position() < at + 5:
        raise Failed("paused at %.1f s, resumed at %.1f s" % (at, r.position()))
    r.do("Stop")
    r.shows("Stopped")
    ph.silent()
    r.do("Play")
    r.plays()
    r.reaches(0)


def gapless(ph):
    """a song runs into the next one with no silence, and MPRIS shows the next one"""
    r = Ryugin(ph).start()
    since = ph.mark()
    r.seek(56)
    r.plays("Creek")
    r.reaches(1)
    ph.never(QUIET, since)


def gapless_title(ph):
    """the next song's title comes with its sound, not over the end of the song before"""
    r = Ryugin(ph).start()
    r.seek(56)
    since = ph.mark()
    wait("the next title", lambda: r.title() == "Creek", now=r.now)
    shown = time.monotonic()
    ph.heard("speaker", IHF[FIRST] + SONGS["Creek"])
    heard = float(ph.lines(since)[-1].split()[0])
    if heard - shown > 1:
        raise Failed("the title came %.1f s before the song" % (heard - shown))


def skip(ph):
    """next and previous"""
    r = Ryugin(ph).start()
    r.do("Next")
    r.plays("Creek")
    r.do("Next")
    r.plays("Feel")
    r.do("Previous")
    r.plays("Creek")


def seek(ph):
    """seek forth and back: the sound goes on from there"""
    r = Ryugin(ph).start()
    since = ph.mark()
    for s in (40, 10, 50):
        r.seek(s)
        r.reaches(s + 1)
        r.plays()
    ph.never(QUIET, since)


def seek_untabled(ph):
    """seek in a FLAC file with no seek table"""
    r = Ryugin(ph, s0="untabled").start()
    r.seek(40)
    r.reaches(42)
    r.plays()


def last_second(ph):
    """at the very end, the next song already loading: seek back, then stop, stay on this song"""
    r = Ryugin(ph).start()
    r.seek(56)
    r.reaches(59)
    r.seek(20)
    r.reaches(21)
    r.plays()
    r.seek(56)
    r.reaches(59)
    r.do("Stop")
    r.shows("Stopped")
    r.do("Play")
    r.plays()
    r.reaches(0)


def headphones(ph):
    """headphones: the sound follows; pulled out, pause, and Play goes on on the speaker"""
    r = Ryugin(ph).start()
    ph.set_jack(1)
    r.plays(device="headphone", db=LINEOUT[8])
    ph.set_jack(0)
    r.shows("Paused")
    ph.silent()
    r.do("Play")
    r.plays()


def bluetooth(ph):
    """a headset takes the sound; when it leaves, pause, and no note on the speaker"""
    r = Ryugin(ph).start()
    ph.bluetooth()
    ph.expect("a2dp sound")
    ph.silent()
    r.shows("Playing")
    since = ph.mark()
    ph.bluetooth(False)
    r.shows("Paused")
    ph.stays(2, SOUND, since)
    r.do("Play")
    r.plays()


def call(ph):
    """a phone call pauses the song, which goes on after"""
    r = Ryugin(ph).start()
    r.reaches(2)
    ph.cellular("active", "earpieceforcall")
    r.shows("Paused")
    ph.silent()
    at = r.position()
    ph.cellular("inactive", "ihf")
    r.plays()
    if r.position() < at:
        raise Failed("paused at %.1f s, resumed at %.1f s" % (at, r.position()))


def voip(ph):
    """an app's call too"""
    r = Ryugin(ph).start()
    app = ph.play("app", "media.role=phone")
    r.shows("Paused")
    app.stop()
    r.plays()


def stays_paused(ph, r):
    """The call ends: the song the user paused does not play."""
    since = ph.mark()
    ph.cellular("inactive", "ihf")
    ph.routed("normal")
    ph.stays(3, SOUND, since)
    r.shows("Paused")


def call_paused_before(ph):
    """paused before a call: still paused after it"""
    r = Ryugin(ph).start()
    r.do("Pause")
    ph.silent()
    ph.cellular("active", "earpieceforcall")
    ph.routed("call", "earpiece")
    stays_paused(ph, r)


def call_paused_in(ph):
    """played and paused again by the user in a call: still paused after it"""
    r = Ryugin(ph).start()
    ph.cellular("active", "earpieceforcall")
    r.shows("Paused")
    ph.silent()
    r.do("Play")
    r.shows("Playing")
    r.do("Pause")
    r.shows("Paused")
    ph.silent()
    stays_paused(ph, r)


def alarm(ph):
    """an alarm, then a ringtone, over the song: it comes back after each"""
    r = Ryugin(ph).start()
    for event in ("alarm-clock-elapsed", "phone-incoming-call"):
        bell = ph.play("bell", "event.id=" + event)
        ph.heard("speaker", 0)
        bell.stop()
        r.plays()


def restart_sound(ph):
    """PipeWire, its PulseAudio side and WirePlumber: killed, then started again."""
    for name in ("pipewire", "pulse", "wireplumber"):
        ph.kill(name)
    os.unlink(ph.dir + "/run/pipewire-0")
    ph.start_pipewire()
    ph.start_wireplumber()


def restart(ph):
    """the sound server restarts under the song: stopped, and Play goes on from there"""
    r = Ryugin(ph).start()
    r.seek(30)
    r.reaches(31)
    restart_sound(ph)
    r.shows("Stopped")
    r.do("Play")
    r.plays()
    r.reaches(31)


def restart_paused(ph):
    """the sound server restarts while paused: Play goes on from there"""
    r = Ryugin(ph).start()
    r.seek(30)
    r.reaches(31)
    r.do("Pause")
    ph.silent()
    restart_sound(ph)
    r.do("Play")
    r.plays()
    r.reaches(31)


def killed(ph):
    """killed while it plays: the next run removes the song GStreamer kept on disk, and plays"""
    def kept():
        return [f for f in os.listdir(ph.dir + "/.cache") if f.startswith("ryugin-")]
    r = Ryugin(ph).start()
    wait("the song on disk", lambda: len(kept()) == 1, now=lambda: os.listdir(ph.dir + "/.cache"))
    ph.kill("ryugin")
    old = kept()
    r.launch()
    r.start()
    if old[0] in kept():
        raise Failed("left behind: " + old[0])


def missing(ph):
    """a song Navidrome does not have (404): silence, then next plays the one after"""
    r = Ryugin(ph, s1=None).start()
    r.do("Next")
    ph.silent()
    r.do("Next")
    r.plays("Feel")


def missing_status(ph):
    """a song Navidrome does not have (404): MPRIS does not say it plays"""
    r = Ryugin(ph, s1=None).start()
    r.do("Next")
    ph.silent()
    r.shows("Stopped")


def missing_next(ph):
    """the next song is a 404: this one plays to its last second, then the missing one shows, stopped"""
    r = Ryugin(ph, s1=None).start()
    since = ph.mark()
    r.seek(56)
    r.reaches(59)
    ph.never(QUIET, since)
    r.shows("Stopped")
    if r.title() != "Creek":
        raise Failed("stopped on " + r.title())
    r.do("Next")
    r.plays("Feel")


UNEVEN = {"s0": "loud", "s1": "tagged", "s2": "faint"}


def even_volume(ph):
    """even volume: a loud, a wrongly tagged and a faint song come out alike; a new one at a usual gain"""
    def measured(n):
        def lines():
            path = ph.dir + "/.cache/ryugin/loudness"
            return open(path, encoding="utf-8").read().splitlines() if os.path.exists(path) else []
        wait("%d songs measured" % n, lambda: len(lines()) >= n, now=lines)
    r = Ryugin(ph, "[player]\nreplayGain=true\n", {"Blink": -1.9, "Creek": -12, "Feel": -12}, **UNEVEN)
    r.start()       # never seen: 7 dB down, as an unknown song
    measured(2)     # it, and the next one
    r.plays()       # no jump in the song
    since = ph.mark()
    r.seek(56)
    r.plays("Creek")
    ph.never(QUIET, since)
    measured(3)
    r.do("Next")
    r.plays("Feel")
    r.levels["Blink"] = -12
    r.do("Previous")
    r.plays("Creek")
    r.do("Previous")
    r.plays()       # known now


def even_volume_off(ph):
    """even volume off: each song as its file is, tag or not, and none is measured"""
    r = Ryugin(ph, levels={"Blink": 5.1, "Creek": -4, "Feel": -20}, **UNEVEN).start()
    r.do("Next")
    r.plays("Creek")
    r.do("Next")
    r.plays("Feel")
    if os.path.exists(ph.dir + "/.cache/ryugin/loudness"):
        raise Failed("measured, with even volume off")


CASES = [play, pause, gapless, gapless_title, skip, seek, seek_untabled, last_second, headphones, bluetooth,
         call, voip, call_paused_before, call_paused_in, alarm, restart, restart_paused, killed, missing,
         missing_status, missing_next, even_volume, even_volume_off]
