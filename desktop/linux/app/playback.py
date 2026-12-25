"""GStreamer adapter for the packaged, local-only DA2 Media fixtures."""

from dataclasses import dataclass
from pathlib import Path

import gi

gi.require_version("Gst", "1.0")
gi.require_version("GstApp", "1.0")
from gi.repository import Gst, GstApp

FIXTURES = {"audio": "tone.flac", "video": "marker.webm", "corrupt": "corrupt.webm"}
FIXTURE_SEEK_US = 5_000_000
WIDTH, HEIGHT = 160, 96
ROOT = Path(__file__).resolve().with_name("media-fixtures")


@dataclass(frozen=True)
class DecodedSample:
    pts_ms: int
    data: bytes
    caps: str


class PlaybackError(Exception):
    def __init__(self, message, *, domain="makaw-qa", code=0):
        super().__init__(message)
        self.domain, self.code = domain, code


def element(factory, name):
    value = Gst.ElementFactory.make(factory, name)
    if value is None:
        raise PlaybackError(f"The {factory} GStreamer element isn’t available.")
    return value


def configure_monitor(sink, caps):
    # Consume on the GTK main context, not from a GStreamer streaming thread.
    if not isinstance(sink, GstApp.AppSink):
        raise PlaybackError("The GStreamer sample sink isn’t available.")
    sink.set_property("sync", True)
    sink.set_property("wait-on-eos", False)
    sink.set_property("max-buffers", 2)
    sink.set_property("drop", True)
    sink.set_property("caps", Gst.Caps.from_string(caps))


class LocalPlayback:
    def __init__(self, kind, *, monitor_audio=False):
        Gst.init(None)
        self.kind = kind
        self.pipeline = element("playbin", "makaw-fixture-player")
        self.bus = self.pipeline.get_bus()
        self.video = element("appsink", "video-frames")
        configure_monitor(self.video, f"video/x-raw,format=RGBA,width={WIDTH},height={HEIGHT}")
        self.audio = None
        if monitor_audio:
            # Exercise the actual PulseAudio-compatible output and measure the same
            # decoded PCM on a bounded side branch, never instead of the output.
            audio_sink = Gst.parse_bin_from_description(
                "audioconvert ! audioresample ! "
                "audio/x-raw,format=S16LE,rate=16000,channels=1 ! tee name=route "
                "route. ! queue ! pulsesink name=audio-output "
                "route. ! queue max-size-buffers=4 leaky=downstream ! appsink name=audio-samples", True)
            self.output = audio_sink.get_by_name("audio-output")
            self.audio = audio_sink.get_by_name("audio-samples")
            configure_monitor(self.audio, "audio/x-raw,format=S16LE,rate=16000,channels=1")
        else:
            audio_sink = self.output = element("pulsesink", "audio-output")
        self.pipeline.set_property("audio-sink", audio_sink)
        self.pipeline.set_property("video-sink", self.video)
        self.pipeline.set_property("uri", (ROOT / FIXTURES[kind]).as_uri())

    def set_playing(self, playing):
        state = Gst.State.PLAYING if playing else Gst.State.PAUSED
        if self.pipeline.set_state(state) == Gst.StateChangeReturn.FAILURE:
            self.check_bus()
            raise PlaybackError(f"The pipeline couldn’t enter {state.value_nick}.")

    def set_volume(self, value):
        self.pipeline.set_property("volume", value)

    def check_bus(self):
        message = self.bus.pop_filtered(Gst.MessageType.ERROR | Gst.MessageType.EOS)
        if message is None:
            return False
        if message.type == Gst.MessageType.ERROR:
            error, _debug = message.parse_error()
            raise PlaybackError(error.message, domain=error.domain, code=error.code)
        return True

    def time_us(self):
        pos_ok, pos = self.pipeline.query_position(Gst.Format.TIME)
        dur_ok, dur = self.pipeline.query_duration(Gst.Format.TIME)
        return pos // Gst.USECOND if pos_ok and pos >= 0 else None, dur // Gst.USECOND if dur_ok and dur > 0 else None

    def seek(self, position_us):
        return self.pipeline.seek_simple(Gst.Format.TIME, Gst.SeekFlags.FLUSH | Gst.SeekFlags.ACCURATE,
                                         position_us * Gst.USECOND)

    def pull_sample(self, *, paused=False):
        sink = self.video if self.kind == "video" else self.audio if self.kind == "audio" else None
        sample = None
        if sink is not None:
            sample = sink.try_pull_preroll(0) if paused else sink.try_pull_sample(0)
        if sample is None:
            return None
        buf = sample.get_buffer()
        size = buf.get_size()
        if buf.pts == Gst.CLOCK_TIME_NONE:
            raise PlaybackError("The decoded sample had no timestamp.")
        if ((self.kind == "video" and size != WIDTH * HEIGHT * 4)
                or (self.kind == "audio" and (size <= 0 or size % 2 or size > 65536))):
            raise PlaybackError("The decoded sample didn’t match the bounded fixture format.")
        return DecodedSample(buf.pts // Gst.MSECOND, buf.extract_dup(0, size), sample.get_caps().to_string())

    def factories(self):
        names = set()
        iterator = self.pipeline.iterate_recurse()
        for _ in range(128):
            result, current = iterator.next()
            if result == Gst.IteratorResult.OK:
                factory = current.get_factory()
                if factory:
                    names.add(factory.get_name())
            elif result == Gst.IteratorResult.RESYNC:
                names.clear()
                iterator.resync()
            else:
                break
        return sorted(names)

    def close(self):
        _, before, _ = self.pipeline.get_state(0)
        result = self.pipeline.set_state(Gst.State.NULL)
        _, after, pending = self.pipeline.get_state(0)
        return {"before": before.value_nick, "after": after.value_nick, "pending": pending.value_nick,
                "clean": result == Gst.StateChangeReturn.SUCCESS and after == Gst.State.NULL
                and pending == Gst.State.VOID_PENDING}
