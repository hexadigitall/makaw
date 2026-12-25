"""Opt-in fault driver for the installed GTK proof; replaces only its test driver."""

import errno
from hashlib import sha256
import json
import os
from pathlib import Path
from stat import S_IMODE
from struct import iter_unpack
import sys
from time import monotonic


LIB = Path("/usr/lib/makaw-linux-browser-qa")
sys.path.insert(0, str(LIB))
import main as installed_main
import shell
from gi.repository import GLib
from media_probe import require
from playback import FIXTURES, ROOT, Gst


def write_json(path, value):
    with path.open("x", encoding="utf-8") as output:
        json.dump(value, output, indent=2)
        output.write("\n")


def preflight(case, evidence):
    require(os.geteuid() != 0, "Fault probe must not run as root")
    registry = Path(os.environ["GST_REGISTRY_1_0"])
    require(registry.is_absolute() and not registry.exists(), "Use a fresh private GStreamer registry")
    marker = ROOT / FIXTURES["video"]
    mode = S_IMODE(marker.stat().st_mode)
    try:
        digest, read_errno = sha256(marker.read_bytes()).hexdigest(), None
    except OSError as ex:
        digest, read_errno = None, ex.errno

    Gst.init(None)
    elements = Gst.ElementFactory.list_get_elements(Gst.ELEMENT_FACTORY_TYPE_DECODER, Gst.Rank.NONE)
    matches = Gst.ElementFactory.list_filter(
        elements, Gst.Caps.from_string("video/x-vp8"), Gst.PadDirection.SINK, False)
    vp8_caps_matches = sorted(
        ({"name": factory.get_name(), "klass": factory.get_metadata("klass"), "rank": factory.get_rank()}
         for factory in matches), key=lambda entry: entry["name"])
    # Caps also match autoplugging bins and the rank-zero fake video test element.
    # Neither can decode VP8; keep every other candidate, even if unranked.
    vp8_decoders = [entry["name"] for entry in vp8_caps_matches if entry["klass"] != "Generic/Bin/Decoder"
                    and (entry["name"], entry["rank"]) != ("fakevideodec", 0)]
    plugins = {}
    for name in ("flacdec", "matroskademux", "pulsesink", "vp8dec"):
        factory = Gst.ElementFactory.find(name)
        plugins[name] = factory.get_plugin().get_filename() if factory else None

    write_json(evidence / "preflight.json", {
        "case": case, "uid": os.geteuid(), "mount_namespace": os.readlink("/proc/self/ns/mnt"),
        "marker": {"path": str(marker), "mode": oct(mode), "read_errno": read_errno, "read_sha256": digest},
        "gstreamer": Gst.version_string(), "plugins": plugins, "vp8_decoders": vp8_decoders,
        "vp8_caps_matches": vp8_caps_matches,
        "registry": str(registry), "plugin_system_path": os.environ.get("GST_PLUGIN_SYSTEM_PATH_1_0"),
    })
    require(all(plugins[name] for name in ("flacdec", "matroskademux", "pulsesink")), "Recovery runtime unavailable")
    if case == "denied-read":
        require(read_errno == errno.EACCES and mode == 0 and "vp8dec" in vp8_decoders,
                "Expected EACCES on the bound marker with the normal VP8 decoder present")
    else:
        require(digest and not vp8_decoders and plugins["vp8dec"] is None,
                "Expected readable marker and no VP8-capable decoder")


class FaultProbe:
    def __init__(self, window, case):
        self.window, self.media, self.case = window, window.media, case
        self.surface = self.first_pts = None
        self.stage = "start"
        self.deadline = monotonic() + 20
        GLib.timeout_add(35, self.advance)

    def invoke(self, command):
        require(self.window.actions[command].get_enabled(), f"{command} is not enabled")
        self.window.dispatch(command)

    def advance(self):
        try:
            require(monotonic() < self.deadline, f"Timed out at {self.stage}")
            app = self.window.get_application()
            require(app.get_windows() == [self.window], "Expected one GTK window throughout recovery")
            if self.stage == "start":
                if self.window.get_mapped():
                    self.surface = self.window.get_surface()
                    require(self.surface is not None, "Expected a mapped GTK surface")
                    self.stage = "failed-video"
                    self.invoke("media-video")
                return True
            require(self.window.get_mapped() and self.window.get_surface() == self.surface,
                    "Recovery did not stay on the same GTK surface")
            if self.stage == "failed-video":
                if self.media.error is None:
                    require(not self.media.playing, "Injected video fault played instead of failing")
                    return True
                self.check_feedback()
                self.stage = "audio-recovery"
                self.invoke("media-audio")
                return True
            require(self.media.error is None, f"FLAC recovery failed: {self.media.error}")
            if self.check_audio():
                app.result = 0
                self.invoke("close")
                return False
            return True
        except Exception as ex:
            self.window.trace("media-fault-probe-failed", stage=self.stage, error=str(ex))
            self.window.get_application().result = 1
            self.window.close()
            return False

    def check_feedback(self):
        media = self.media
        if self.case == "denied-read":
            expected = ("gst-resource-error-quark", int(Gst.ResourceError.OPEN_READ))
        else:
            expected = ("gst-core-error-quark", int(Gst.CoreError.MISSING_PLUGIN))
        error = media.error
        require((error.domain, error.code) == expected,
                f"Unexpected GStreamer error: {error.domain}/{error.code} {error}")
        message = media.message.get_text()
        require(media.message.get_mapped() and "Couldn’t play marker.webm." in message
                and str(error) in message and "Choose another fixture to continue." in message,
                f"Recovery instructions not visible: {message}")
        disabled = ["media-play", "media-pause", "media-toggle", "media-stop", "media-seek"]
        require(media.player is None and media.picture.get_paintable() is None and media.clock.get_text() == "— / —"
                and all(not self.window.actions[name].get_enabled() for name in disabled),
                "Failed video left live transport or stale playback state")
        self.window.trace("media-fault-feedback", case=self.case, label=message, mapped=True, disabled=disabled)

    def check_audio(self):
        media = self.media
        sample = media.sample
        if not media.playing or sample is None or media.position_ms is None or media.duration_ms is None:
            return False
        if self.first_pts is None:
            self.first_pts = sample.pts_ms
        if sample.pts_ms - self.first_pts < 90:
            return False
        samples = [value for (value,) in iter_unpack("<h", sample.data)]
        require(len(samples) > 1 and sample.caps.startswith("audio/x-raw"), "Missing decoded PCM")
        changes = sum((a < 0) != (b < 0) for a, b in zip(samples, samples[1:]))
        frequency = round(8000 * changes / (len(samples) - 1))
        player = media.player
        factories = player.factories()
        _, output, _ = player.output.get_state(0)
        require(player.kind == "audio" and "flacdec" in factories and "pulsesink" in factories
                and output == Gst.State.PLAYING and abs(frequency - 400) <= 25
                and (min(samples), max(samples)) == (-1024, 1024)
                and 0 <= self.first_pts < sample.pts_ms <= 1500 and 0 <= media.position_ms <= 1500
                and 7900 <= media.duration_ms <= 8100 and media.message.get_text() == "Playing tone.flac.",
                "FLAC recovery did not reach a playing PulseAudio route and the expected tone")
        self.window.trace("media-fault-recovered", same_mapped_surface=True, label=media.message.get_text(),
                          frequency_hz=frequency, first_pts_ms=self.first_pts, sample_pts_ms=sample.pts_ms,
                          position_ms=media.position_ms, duration_ms=media.duration_ms, raw_bytes=len(sample.data),
                          caps=sample.caps, factories=factories, output_state=output.value_nick)
        return True


def verify_trace(profile):
    traces = list(profile.glob("app-*.jsonl"))
    require(len(traces) == 1, "Expected one installed app process")
    events = [json.loads(line) for line in traces[0].read_text(encoding="utf-8").splitlines()]
    journey = [event for event in events if event["event"].startswith("media-")
               or event["event"] in ("window-close", "app-exit")]
    require([event["event"] for event in journey] == [
        "media-open", "media-error", "media-pipeline-null", "media-fault-feedback", "media-open", "media-playing",
        "media-fault-recovered", "window-close", "media-pipeline-null", "app-exit",
    ], "Incomplete fault → recovery → close trace")
    opened, failure, failed_stop, feedback, recovery_open, _, recovery, close, close_stop, exit_event = journey
    require((opened["kind"], failure["kind"], recovery_open["kind"]) == ("video", "video", "audio"),
            "Wrong fixtures in the recovery trace")
    require([(entry["kind"], entry["reason"]) for entry in (failed_stop, close_stop)] ==
            [("video", "error"), ("audio", "window-close")]
            and all(entry["clean"] and entry["after"] == "null" and entry["pending"] == "void-pending"
                    for entry in (failed_stop, close_stop)), "A pipeline did not return to NULL")
    require(events[-3:] == [close, close_stop, exit_event] and close["pending_media"]
            and close_stop["before"] == "playing" and exit_event["status"] == 0,
            "Did not close normally with recovered FLAC still playing")
    return {"passed": True, "pid": events[0]["pid"], "failure": failure, "feedback": feedback,
            "recovery": recovery, "teardown": [failed_stop, close_stop], "app_exit": exit_event["status"]}


if __name__ == "__main__":
    case, profile, evidence = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
    require(case in ("denied-read", "missing-vp8"), "Unknown fault")
    preflight(case, evidence)
    shell.MediaProbe = lambda window: FaultProbe(window, case)
    sys.argv = ["makaw-linux-browser-qa", "open", str(profile), "--probe", "media"]
    status = installed_main.main()
    if status == 0:
        write_json(evidence / "proof-summary.json", verify_trace(profile))
    raise SystemExit(status)
