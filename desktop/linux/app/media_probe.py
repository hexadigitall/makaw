"""Opt-in installed proof: validate decoded content before and after each seek."""

from struct import iter_unpack
from time import monotonic

from gi.repository import GLib

from playback import FIXTURE_SEEK_US, HEIGHT, WIDTH


def require(condition, message):
    if not condition:
        raise ValueError(message)


class MediaProbe:
    def __init__(self, window):
        self.window, self.media = window, window.media
        self.stage = "audio-start"
        self.first_pts = None
        self.deadline = monotonic() + 20
        self.invoke("media-audio")
        GLib.timeout_add(35, self.advance)

    def invoke(self, command, parameter=None):
        action = self.window.actions[command]
        require(action.get_enabled(), f"{command} is not enabled in this state")
        action.activate(parameter)

    def advance(self):
        try:
            require(monotonic() < self.deadline, f"Timed out at {self.stage}")
            return self.check_stage()
        except (ValueError, GLib.Error) as ex:
            self.window.trace("media-probe-failed", stage=self.stage, error=str(ex))
            return self.finish(False)

    def check_stage(self):
        if self.stage == "corrupt":
            if self.media.error is None:
                return True
            require(self.media.error.domain == "gst-stream-error-quark", "Expected a GStreamer stream error")
            require(self.media.player is None and not self.window.actions["media-seek"].get_enabled(),
                    "Failed fixture left a playable pipeline")
            require("Choose another fixture" in self.media.message.get_text(), "No recovery instruction")
            self.stage = "video-recovery"
            self.invoke("media-video")
            return True

        require(self.media.error is None, f"Playback failed unexpectedly: {self.media.error}")
        sample, pos, dur = self.media.sample, self.media.position_ms, self.media.duration_ms
        if not self.media.playing or sample is None or pos is None or dur is None or self.media.seek_pending is not None:
            return True
        seek = self.stage.endswith("-seek")
        floor, ceiling = (4900, 5750) if seek else (0, 1500)
        if sample.pts_ms < floor or pos < floor:
            return True
        require(sample.pts_ms <= ceiling and pos <= ceiling, f"{self.stage}: position out of range")
        if self.first_pts is None:
            self.first_pts = sample.pts_ms
        if sample.pts_ms - self.first_pts < 90:
            return True
        require(7900 <= dur <= 8100, f"Unexpected duration {dur} ms")
        p = self.media.player
        factories = p.factories()
        details = {"stage": self.stage, "kind": p.kind, "duration_ms": dur, "position_ms": pos,
                   "first_pts_ms": self.first_pts, "sample_pts_ms": sample.pts_ms, "raw_bytes": len(sample.data),
                   "caps": sample.caps, "factories": factories}
        if p.kind == "audio":
            samples = [value for (value,) in iter_unpack("<h", sample.data)]
            require(len(samples) > 1, "Not enough decoded audio to measure a tone")
            transitions = sum((a < 0) != (b < 0) for a, b in zip(samples, samples[1:]))
            frequency = round(8000 * transitions / (len(samples) - 1))
            require(abs(frequency - (800 if seek else 400)) <= 25, f"Unexpected decoded tone: {frequency} Hz")
            require(min(samples) == -1024 and max(samples) == 1024 and "flacdec" in factories, "FLAC did not decode")
            _, sink_state, _ = p.output.get_state(0)
            require(sink_state.value_nick == "playing" and "pulsesink" in factories, "Audio output was not playing")
            details.update(frequency_hz=frequency, minimum=min(samples), maximum=max(samples),
                           output_state=sink_state.value_nick)
        else:
            offset = ((HEIGHT // 2) * WIDTH + WIDTH // 2) * 4
            r, g, b, a = sample.data[offset:offset + 4]
            require(a == 255 and g <= 25 and ((b >= 230 and r <= 25) if seek else (r >= 230 and b <= 25)),
                    f"Unexpected decoded marker: {(r, g, b, a)}")
            picture = self.media.picture
            texture = picture.get_paintable()
            require(picture.get_mapped() and texture is not None and
                    (texture.get_intrinsic_width(), texture.get_intrinsic_height()) == (WIDTH, HEIGHT)
                    and "vp8dec" in factories, "Decoded frame did not reach a mapped GTK picture")
            details.update(center_rgba=[r, g, b, a], picture_mapped=picture.get_mapped())
        self.window.trace("media-sample", **details)
        self.first_pts = None
        if self.stage == "audio-start":
            self.stage = "audio-seek"
            self.invoke("media-seek", GLib.Variant("x", FIXTURE_SEEK_US))
        elif self.stage == "audio-seek":
            self.stage = "corrupt"
            self.invoke("media-corrupt")
        elif self.stage == "video-recovery":
            self.stage = "video-seek"
            self.invoke("media-seek", GLib.Variant("x", FIXTURE_SEEK_US))
        else:
            return self.finish(True)
        return True

    def finish(self, passed):
        self.window.get_application().result = 0 if passed else 1
        self.window.trace("media-probe-complete", passed=passed)
        self.invoke("close")
        return False
