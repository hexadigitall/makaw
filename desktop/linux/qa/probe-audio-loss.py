"""Exercise loss and restart of a private PulseAudio server in the installed GTK QA app."""

from hashlib import sha256
import json
import os
from pathlib import Path
import re
from struct import iter_unpack
from subprocess import DEVNULL, Popen, STDOUT, TimeoutExpired, run
import sys
from time import monotonic, sleep


sys.path.insert(0, "/usr/lib/makaw-linux-browser-qa")
import main as installed_main
import shell
from gi.repository import GLib
from media_probe import require
from playback import Gst


SINK = "makaw_qa"
PCM_BYTES = 3200  # 100 ms of 16 kHz mono S16LE.


def save_json(path, data):
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


def stop_child(child):
    if child.poll() is None:
        child.terminate()
    try:
        return child.wait(timeout=2)
    except TimeoutExpired:
        child.kill()
        child.wait()
        raise ValueError("A test subprocess required forced termination")


class PrivatePulse:
    def __init__(self, prefix, base, evidence):
        self.bin = prefix / "usr/bin"
        self.evidence = evidence
        self.server = self.capture = None
        state = base / "pulse"
        self.socket = state / "native"
        require(re.fullmatch(r"/[A-Za-z0-9/_.-]+", str(state)) and len(os.fsencode(self.socket)) < 108,
                "Use a short TMPDIR without spaces for the private Unix socket")
        state.mkdir(mode=0o700)
        runtime = state / "runtime"
        runtime.mkdir(mode=0o700)
        cookie = state / "cookie"
        cookie.write_bytes(os.urandom(256))
        client_config = state / "client.conf"
        client_config.write_text("autospawn = no\nenable-shm = no\n", encoding="ascii")
        self.address = f"unix:{self.socket}"
        # Do not use or autospawn on the login/WSLg connection, even during outage.
        os.environ.update(PULSE_SERVER=self.address, PULSE_COOKIE=str(cookie), PULSE_SINK=SINK,
                          PULSE_RUNTIME_PATH=str(runtime), PULSE_CLIENTCONFIG=str(client_config))
        lib = prefix / "usr/lib/x86_64-linux-gnu"
        modules = list((prefix / "usr/lib").glob("pulse-*/modules/module-null-sink.so"))
        require(len(modules) == 1 and modules[0].with_name("module-native-protocol-unix.so").is_file(),
                "Expected one matching set of PulseAudio test modules")
        self.env = dict(os.environ, LD_LIBRARY_PATH=f"{lib}:{lib / 'pulseaudio'}:{modules[0].parent}")
        config = state / "private.pa"
        config.write_text(f"load-module module-null-sink sink_name={SINK} rate=16000 channels=1 "
                          f"channel_map=mono format=s16le\nset-default-sink {SINK}\n"
                          f"load-module module-native-protocol-unix socket={self.socket} auth-cookie={cookie}\n",
                          encoding="ascii")
        self.options = ["-n", "-F", str(config), f"--dl-search-path={modules[0].parent}",
                        "--daemonize=no", "--use-pid-file=no", "--exit-idle-time=-1", "--fail=yes",
                        "--high-priority=no", "--realtime=no", "--disable-shm=yes", "--disallow-exit=yes",
                        "--disallow-module-loading=yes",
                        "--log-target=stderr", "--log-level=info"]
        self.pcm = state / "monitor.pcm"

    def start(self, stage):
        require(self.server is None or self.server.poll() is not None, "Private server already running")
        with (self.evidence / f"pulse-{stage}.log").open("xb") as log:
            self.server = Popen([self.bin / "pulseaudio", *self.options], env=self.env,
                                stdin=DEVNULL, stdout=log, stderr=STDOUT)
        return self.server.pid

    def pactl(self, *args):
        return run([self.bin / "pactl", "--server", self.address, *args], env=self.env,
                   capture_output=True, text=True, timeout=2, check=False)

    def devices(self, list_name):
        response = self.pactl("--format=json", "list", list_name)
        require(response.returncode == 0, f"pactl {list_name}: {response.stderr.strip()}")
        return json.loads(response.stdout)

    def ready(self, stage):
        require(self.server.poll() is None, f"Private PulseAudio exited during {stage}")
        if not self.socket.is_socket():
            return False
        response = self.pactl("info")
        if response.returncode != 0:
            return False
        require(f"Server String: {self.address}\n" in response.stdout and f"Default Sink: {SINK}\n" in response.stdout,
                "Unexpected PulseAudio server or sink")
        sinks = self.devices("sinks")
        require([sink["name"] for sink in sinks] == [SINK] and not self.devices("sink-inputs"),
                "Expected exactly one idle virtual route")
        (self.evidence / f"pulse-{stage}-info.txt").write_text(response.stdout, encoding="utf-8")
        save_json(self.evidence / f"pulse-{stage}-sink.json", sinks[0])
        return True

    def record(self, stage):
        sinks, inputs = self.devices("sinks"), self.devices("sink-inputs")
        require(len(sinks) == len(inputs) == 1 and sinks[0]["name"] == SINK
                and inputs[0]["sink"] == sinks[0]["index"] and not inputs[0]["corked"] and not inputs[0]["mute"]
                and inputs[0]["properties"].get("application.process.id") == str(os.getpid()),
                "The installed app has no live stream on the private sink")
        save_json(self.evidence / f"pulse-{stage}-stream.json", inputs[0])
        with self.pcm.open("wb") as pcm, (self.evidence / f"pulse-{stage}-capture.log").open("xb") as log:
            self.capture = Popen([self.bin / "parec", "--server", self.address, "--device", f"{SINK}.monitor",
                                  "--raw", "--format=s16le", "--rate=16000", "--channels=1", "--latency-msec=40"],
                                 env=self.env, stdin=DEVNULL, stdout=pcm, stderr=log)
        return inputs[0]["index"]

    def sample(self, stage):
        # Wait for a complete non-silent window from the independently recorded output.
        require(self.capture.poll() is None, "The private sink monitor stopped unexpectedly")
        data = self.pcm.read_bytes()
        for offset in range(0, len(data) - PCM_BYTES + 1, PCM_BYTES):
            chunk = data[offset:offset + PCM_BYTES]
            samples = [value for (value,) in iter_unpack("<h", chunk)]
            minimum, maximum = min(samples), max(samples)
            changes = sum((a < 0) != (b < 0) for a, b in zip(samples, samples[1:]))
            hz = round(8000 * changes / (len(samples) - 1))
            if abs(hz - 400) <= 20 and (minimum, maximum) == (-1024, 1024):
                stop_child(self.capture)
                self.capture = None
                (self.evidence / f"pulse-{stage}.pcm").write_bytes(chunk)
                return {"frequency_hz": hz, "minimum": minimum, "maximum": maximum, "bytes": len(chunk),
                        "pcm_sha256": sha256(chunk).hexdigest()}
        return None

    def cleanup(self):
        try:
            if self.capture:
                stop_child(self.capture)
        finally:
            if self.server:
                stop_child(self.server)


class AudioLossProbe:
    def __init__(self, window, pulse):
        self.window, self.media, self.pulse = window, window.media, pulse
        self.stage = "start"
        self.surface = self.stream_index = None
        self.deadline = monotonic() + 22
        GLib.timeout_add(35, self.advance)

    def invoke(self, command):
        require(self.window.actions[command].get_enabled(), f"{command} is not enabled")
        self.window.dispatch(command)

    def advance(self):
        try:
            return self.check()
        except Exception as ex:
            self.window.trace("audio-loss-probe-failed", stage=self.stage, error=str(ex))
            self.window.get_application().result = 1
            self.window.close()
            return False

    def check(self):
        require(monotonic() < self.deadline, f"Timed out at {self.stage}")
        w, p, media = self.window, self.pulse, self.media
        require(w.get_application().get_windows() == [w], "Expected one GTK window throughout")
        if self.stage == "start":
            if w.get_mapped():
                self.surface = w.get_surface()
                require(self.surface is not None, "No mapped GTK surface")
                self.stage = "before"
                self.invoke("media-audio")
            return True
        require(w.get_mapped() and w.get_surface() == self.surface, "Recovery left the original GTK surface")
        if self.stage in ("before", "after"):
            require(media.error is None, f"Unexpected audio error at {self.stage}: {media.error}")
            if not media.playing or media.position_ms is None:
                return True
            require(media.position_ms < 4000 and media.duration_ms == 8000, "Missed the first FLAC segment")
            if self.stream_index is None:
                factories = media.player.factories()
                _, sink_state, _ = media.player.output.get_state(0)
                require("flacdec" in factories and "pulsesink" in factories and sink_state == Gst.State.PLAYING,
                        "GStreamer is not sending decoded FLAC to the output")
                self.stream_index = p.record(self.stage)
            pcm = p.sample(self.stage)
            if pcm is None:
                return True
            w.trace("audio-loss-monitor", stage=self.stage, position_ms=media.position_ms,
                    pulse_pid=p.server.pid, stream_index=self.stream_index, same_mapped_surface=True, **pcm)
            if self.stage == "after":
                w.get_application().result = 0
                self.invoke("close")
                return False
            w.trace("audio-loss-server-stop", pulse_pid=p.server.pid, position_ms=media.position_ms)
            self.stage = "disconnected"
            p.server.terminate()
            return True
        if self.stage == "disconnected":
            if media.error is None or p.server.poll() is None:
                return True
            require(p.server.returncode == 0, "Private server did not shut down normally")
            response = p.pactl("info")
            require(response.returncode != 0 and "Connection refused" in response.stderr,
                    "The private endpoint remained reachable or failed unexpectedly")
            (p.evidence / "pulse-disconnected.txt").write_text(response.stderr, encoding="utf-8")
            error, label = media.error, media.message.get_text()
            # Either the sink's active write or its connection check can report the loss first.
            require(error.domain == "gst-resource-error-quark" and error.code == int(Gst.ResourceError.FAILED)
                    and "Connection terminated" in str(error)
                    and media.message.get_mapped() and "tone.flac" in label and str(error) in label
                    and "Choose another fixture" in label, f"Missing PulseAudio disconnect feedback: {error}")
            require(media.player is None and not any(w.actions[name].get_enabled()
                    for name in ("media-toggle", "media-play", "media-pause", "media-seek", "media-stop")),
                    "Disconnected playback left transport active")
            w.trace("audio-loss-feedback", label=label, mapped=True, server_exit=p.server.returncode)
            restart_pid = p.start("restart")
            w.trace("audio-loss-server-restart", pulse_pid=restart_pid)
            self.stage = "restart"
            return True
        if p.ready("restart"):
            require(media.player is None and media.error is not None, "Audio resumed without an explicit retry")
            self.stage, self.stream_index = "after", None
            self.invoke("media-audio")
        return True


def verify(profile, pulse):
    traces = list(profile.glob("app-*.jsonl"))
    require(len(traces) == 1, "Expected one app process")
    events = [json.loads(line) for line in traces[0].read_text(encoding="utf-8").splitlines()]
    journey = [event for event in events if event["event"].startswith(("media-", "audio-loss-"))
               or event["event"] in ("window-close", "app-exit")]
    require([event["event"] for event in journey] == [
        "media-open", "media-playing", "audio-loss-monitor", "audio-loss-server-stop", "media-error",
        "media-pipeline-null", "audio-loss-feedback", "audio-loss-server-restart", "media-open", "media-playing",
        "audio-loss-monitor", "window-close", "media-pipeline-null", "app-exit",
    ], "Unexpected active playback, loss, retry or close order")
    _, _, before, stop, failure, failed_null, ui, restart, _, _, after, close, closing_null, end = journey
    require(before["pulse_pid"] == stop["pulse_pid"] != restart["pulse_pid"] == after["pulse_pid"]
            and failure["kind"] == "audio" and close["pending_media"] and end["status"] == 0
            and closing_null["before"] == "playing"
            and all(entry["kind"] == "audio" and entry["clean"] and entry["after"] == "null"
                    and entry["pending"] == "void-pending" for entry in (failed_null, closing_null)),
            "Recovered stream did not close through ordinary GTK teardown")
    remaining = pulse.devices("sink-inputs")
    save_json(pulse.evidence / "pulse-after-close-streams.json", remaining)
    require(not remaining, "An audio stream remained after the window closed")
    return {"passed": True, "pid": events[0]["pid"], "monitor_before": before, "monitor_after": after,
            "failure": failure, "feedback": ui, "teardown": [failed_null, closing_null], "app_exit": end["status"],
            "sink_inputs_after_close": remaining}


if __name__ == "__main__":
    prefix, profile, evidence = map(Path, sys.argv[1:])
    require(os.geteuid() != 0, "Run the private PulseAudio server as an ordinary user")
    pulse = PrivatePulse(prefix, profile.parent, evidence)
    try:
        pulse.start("initial")
        deadline = monotonic() + 6
        while not pulse.ready("initial"):
            require(monotonic() < deadline, "The private PulseAudio endpoint did not start")
            sleep(0.05)
        shell.MediaProbe = lambda window: AudioLossProbe(window, pulse)
        sys.argv = ["makaw-linux-browser-qa", "open", str(profile), "--probe", "media"]
        status = installed_main.main()
        if status == 0:
            save_json(evidence / "proof-summary.json", verify(profile, pulse))
    finally:
        pulse.cleanup()
    raise SystemExit(status)
