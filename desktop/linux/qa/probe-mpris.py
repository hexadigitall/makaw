"""Exercise the installed GTK player across a real session bus, from a separate process."""

import json
from pathlib import Path
import subprocess
import sys
from time import monotonic, sleep

from gi.repository import Gio, GLib

BASE = "org.mpris.MediaPlayer2"
PREFIX = BASE + ".makawqa.instance"
PLAYER = BASE + ".Player"
PATH = "/org/mpris/MediaPlayer2"
PROPS = "org.freedesktop.DBus.Properties"
DBUS = "org.freedesktop.DBus"
DBUS_PATH = "/org/freedesktop/DBus"
VARIANT = GLib.Variant


def require(condition, message):
    if not condition:
        raise ValueError(message)


def near(position, expected):
    return abs(position - expected) <= 100_000


def wait_for(what, predicate, timeout=5):
    deadline = monotonic() + timeout
    context = GLib.MainContext.default()
    while monotonic() < deadline:
        while context.pending():
            context.iteration(False)
        result = predicate()
        if result:
            return result
        sleep(0.025)
    raise ValueError(f"Timed out waiting for {what}")


class Client:
    def __init__(self, bus, pid):
        self.bus, self.name = bus, PREFIX + str(pid)
        self.signals = []
        wait_for("the launched process to own its MPRIS name", self.has_owner, timeout=15)
        owner, = self.daemon("GetNameOwner", "(s)", (self.name,))
        bus_pid, = self.daemon("GetConnectionUnixProcessID", "(s)", (owner,))
        require(bus_pid == pid, "The bus name did not belong to the launched process")
        self.owner = owner
        for sender, interface, member, path, arg0 in (
                (owner, PROPS, "PropertiesChanged", PATH, PLAYER), (owner, PLAYER, "Seeked", PATH, None),
                (DBUS, DBUS, "NameOwnerChanged", DBUS_PATH, self.name)):
            self.bus.signal_subscribe(sender, interface, member, path, arg0, Gio.DBusSignalFlags.NONE, self.signal)

    def signal(self, _bus, _name, _path, _interface, member, value):
        self.signals.append((member, value.unpack()))

    def call(self, destination, path, iface, method, signature="()", args=()):
        return self.bus.call_sync(destination, path, iface, method, VARIANT(signature, args), None,
                                  Gio.DBusCallFlags.NO_AUTO_START, 2500, None)

    def daemon(self, method, signature, args):
        return self.call(DBUS, DBUS_PATH, DBUS, method, signature, args).unpack()

    def has_owner(self):
        return self.daemon("NameHasOwner", "(s)", (self.name,))[0]

    def props(self, iface=PLAYER):
        return self.call(self.name, PATH, PROPS, "GetAll", "(s)", (iface,)).unpack()[0]

    def read(self, prop):
        return self.call(self.name, PATH, PROPS, "Get", "(ss)", (PLAYER, prop)).get_child_value(0).get_variant()

    def position(self):
        time = self.read("Position")
        require(time.get_type_string() == "x", "Position is not a signed 64-bit microsecond value")
        return time.unpack()

    def write(self, prop, value):
        self.call(self.name, PATH, PROPS, "Set", "(ssv)", (PLAYER, prop, VARIANT("d", value)))

    def method(self, name, signature="()", args=(), iface=PLAYER):
        return self.call(self.name, PATH, iface, name, signature, args)

    def seek_signals(self):
        return [args[0] for member, args in self.signals if member == "Seeked"]

    def property_signals(self, key):
        return [args[1][key] for member, args in self.signals if member == "PropertiesChanged" and key in args[1]]

    def status(self, target):
        return wait_for(target, lambda: (props if (props := self.props())["PlaybackStatus"] == target else None))

    def seek(self, method, signature, args, position):
        wait_for("CanSeek", lambda: self.props()["CanSeek"])
        previous = len(self.seek_signals())
        self.method(method, signature, args)
        wait_for(f"Seeked after {method}", lambda: len(self.seek_signals()) > previous)
        actual = self.seek_signals()[-1]
        require(len(self.seek_signals()) == previous + 1 and near(actual, position) and near(self.position(), position),
                f"{method} did not settle near {position} µs: {actual}")
        return actual


def check_transport(client):
    playing = client.status("Playing")
    require(playing["CanPlay"] and playing["CanPause"] and playing["CanSeek"] and playing["CanControl"],
            "Missing playback capabilities")
    require(not playing["CanGoNext"] and not playing["CanGoPrevious"], "Unexpected queue controls")
    root = client.props(BASE)
    require(root["CanQuit"] and not root["CanRaise"] and not root["HasTrackList"] and
            not root["SupportedUriSchemes"] and not root["SupportedMimeTypes"], "Misleading fixture capabilities")
    metadata = client.read("Metadata")
    track_id = metadata.lookup_value("mpris:trackid", GLib.VariantType.new("o")).unpack()
    require(metadata.unpack() == {"mpris:trackid": track_id, "mpris:length": 8_000_000, "xesam:title": "marker.webm"},
            "Wrong metadata or unintended source details")

    client.method("Pause")
    client.status("Paused")
    before = client.position()
    sleep(0.28)
    after = client.position()
    require(0 <= before < 4_000_000 and abs(after - before) <= 30_000, "The paused clock did not hold")

    absolute = client.seek("SetPosition", "(ox)", (track_id, 5_000_000), 5_000_000)
    relative = client.seek("Seek", "(x)", (-3_000_000,), absolute - 3_000_000)
    clamped = client.seek("Seek", "(x)", (-10_000_000,), 0)
    wait_for("seek capability after preroll", lambda: client.props()["CanSeek"])
    for track, position in ((track_id + "/stale", 5_000_000), (track_id, -1), (track_id, 8_000_000)):
        client.method("SetPosition", "(ox)", (track, position))
    client.method("Seek", "(x)", (10_000_000,))
    client.method("Next")
    client.method("Previous")
    try:
        client.method("OpenUri", "(s)", ("file:///makaw-qa-outside-fixtures.wav",))
    except GLib.Error as error:
        require(Gio.DBusError.get_remote_error(error) == DBUS + ".Error.NotSupported", "Wrong external URI error")
    else:
        raise ValueError("MPRIS accepted an external URI")
    sleep(0.15)
    require(near(client.position(), 0) and client.props()["Metadata"] == metadata.unpack(),
            "An unsupported command changed the paused position or selection")

    client.write("Volume", 0.35)
    wait_for("Volume notification", lambda: 0.35 in client.property_signals("Volume"))
    require(client.props()["Volume"] == 0.35, "Volume readback did not change")
    try:
        client.write("Rate", 1.5)
    except GLib.Error:
        pass
    else:
        raise ValueError("The bounded player accepted an unsupported rate")
    props = client.props()
    require(props["Rate"] == props["MinimumRate"] == props["MaximumRate"] == 1.0, "Playback rate changed")

    client.method("Play")
    client.status("Playing")
    advancing = wait_for("position advancing again", lambda: (pos if (pos := client.position()) >= 100_000 else None))
    client.method("PlayPause")
    client.status("Paused")
    client.method("PlayPause")
    client.status("Playing")
    client.method("Stop")
    stopped = client.status("Stopped")
    require(client.position() == 0 and not stopped["CanSeek"] and stopped["CanPlay"] and
            stopped["Metadata"] == metadata.unpack(), "Stop did not reset the clock and retain the selected fixture")
    client.method("Play")
    require(client.status("Playing")["Metadata"] == metadata.unpack() and client.position() < 1_000_000,
            "Play did not restart the same selected fixture")
    client.method("Quit", iface=BASE)
    wait_for("bus name release", lambda: not client.has_owner())
    wait_for("NameOwnerChanged on release", lambda: ("NameOwnerChanged", (client.name, client.owner, "")) in client.signals)

    states = client.property_signals("PlaybackStatus")
    require(states[-6:] == ["Paused", "Playing", "Paused", "Playing", "Stopped", "Playing"],
            f"Incorrect state notifications: {states}")
    require(client.seek_signals() == [absolute, relative, clamped] and not client.property_signals("Position"),
            "No-op seeks or position polling emitted incorrect signals")
    return {"metadata": metadata.unpack(), "paused_us": [before, after], "resumed_us": advancing,
            "seeked_us": client.seek_signals(), "state_notifications": states, "volume_readback": props["Volume"],
            "ignored_seek_requests": 4, "external_uri_rejected": True, "bus_released": True}


def check_trace(root, pid, service, seeked):
    events = [json.loads(line) for line in (root / f"app-{pid}.jsonl").read_text(encoding="utf-8").splitlines()]
    require(events[0]["event"] == "app-start" and events[0]["mpris"] and events[0]["phase"] is None,
            "MPRIS proof did not run the opted-in GTK app")
    exports = [item["name"] for item in events if item["event"] == "mpris-exported"]
    require(exports == [service], "Unexpected MPRIS exports")
    require([item["kind"] for item in events if item["event"] == "media-open"] == ["video", "video"],
            "The app did not open and restart only the expected fixture")
    requests = [item for item in events if item["event"] == "media-seek-request"]
    require(len(requests) == 3 and all(item["accepted"] for item in requests), "Wrong number of engine seeks")
    frames = [item for item in events if item["event"] == "media-seek-settled"]
    require([item["position_us"] for item in frames] == seeked, "D-Bus did not report the actual settling positions")
    for index, item in enumerate(frames):
        r, g, b, a = item["center_rgba"]
        require(item["status"] == "Paused" and item["picture_mapped"] and near(item["frame_pts_ms"] * 1000, seeked[index])
                and a == 255 and g <= 25 and ((b >= 230 and r <= 25) if index == 0 else (r >= 230 and b <= 25)),
                "The paused seek did not reach the expected decoded GTK frame")
    require(not any(item["event"] in ("media-error", "mpris-bus-error", "startup-failed") for item in events),
            "Unexpected engine, startup or bus failure")
    require([item["event"] for item in events[-4:]] ==
            ["window-close", "mpris-unexported", "media-pipeline-null", "app-exit"], "Unexpected teardown sequence")
    window, bus, pipeline, app = events[-4:]
    require(window["pending_media"] and bus["name"] == service and bus["released"] and pipeline["clean"] and
            pipeline["before"] == "playing" and pipeline["after"] == "null" and app["status"] == 0,
            "Quit did not close the window, release the service and stop playback cleanly")
    return {"decoded_frames": frames, "pipeline_teardown": pipeline, "app_exit": app["status"],
            "close_to_exit_ms": app["elapsed_ms"] - window["elapsed_ms"]}


def run(root, log):
    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    names, = bus.call_sync(DBUS, DBUS_PATH, DBUS, "ListNames", None, None,
                           Gio.DBusCallFlags.NO_AUTO_START, 2500, None).unpack()
    require(not any(name.startswith(BASE + ".") for name in names), "Use an isolated session bus without other players")
    with log.open("xb") as output:
        proc = subprocess.Popen(["/usr/bin/makaw-linux-browser-qa", "open", str(root), "--mpris", "--start-media", "video"],
                                stdout=output, stderr=subprocess.STDOUT)
        try:
            client = Client(bus, proc.pid)
            result = check_transport(client)
            require(proc.wait(timeout=5) == 0, "Installed GTK process did not exit normally")
            result.update(check_trace(root, proc.pid, client.name, result["seeked_us"]))
            return {"passed": True, "pid": proc.pid, "name": client.name, **result}
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=3)


if __name__ == "__main__":
    print(json.dumps(run(Path(sys.argv[1]), Path(sys.argv[2])), indent=2))
