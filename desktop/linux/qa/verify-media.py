"""Verify the bounded Media journey from the installed app trace and retained source bytes."""

from hashlib import sha256
import json
from pathlib import Path
import sys


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify(root, media):
    expected = ("audio-start", "audio-seek", "video-recovery", "video-seek")
    traces = list(root.glob("app-*.jsonl"))
    require(len(traces) == 1, "Expected one ordinary GTK window process")
    events = [json.loads(line) for line in traces[0].read_text(encoding="utf-8").splitlines()]

    def all_events(name):
        return [entry for entry in events if entry["event"] == name]

    def single(name):
        matches = all_events(name)
        require(len(matches) == 1, f"Expected exactly one {name}")
        return matches[0]

    start = single("app-start")
    require(events[0] == start and start["phase"] == "media", "Media proof was not explicitly launched")
    opened = all_events("media-open")
    require([(entry["kind"], entry["file"]) for entry in opened] ==
            [("audio", "tone.flac"), ("corrupt", "corrupt.webm"), ("video", "marker.webm")], "Wrong fixture order")
    samples = all_events("media-sample")
    require([entry["stage"] for entry in samples] == list(expected), "Missing or misordered sample evidence")
    for entry in samples:
        stage = entry["stage"]
        seek = stage.endswith("-seek")
        floor, ceiling = (4900, 5750) if seek else (0, 1500)
        require(floor <= entry["first_pts_ms"] <= entry["sample_pts_ms"] - 90
                and entry["sample_pts_ms"] <= ceiling and floor <= entry["position_ms"] <= ceiling
                and 7900 <= entry["duration_ms"] <= 8100, f"Unexpected playback range: {stage}")
        if stage.startswith("audio"):
            require(entry["kind"] == "audio" and entry["caps"].startswith("audio/x-raw") and entry["raw_bytes"] > 0
                    and abs(entry["frequency_hz"] - (800 if seek else 400)) <= 25
                    and (entry["minimum"], entry["maximum"]) == (-1024, 1024)
                    and "flacdec" in entry["factories"] and "pulsesink" in entry["factories"]
                    and entry["output_state"] == "playing", f"No decoded FLAC or real audio output: {stage}")
        else:
            r, g, b, a = entry["center_rgba"]
            require(entry["kind"] == "video" and entry["caps"].startswith("video/x-raw")
                    and entry["raw_bytes"] == 61440 and a == 255 and g <= 25
                    and ((b >= 230 and r <= 25) if seek else (r >= 230 and b <= 25))
                    and "vp8dec" in entry["factories"] and entry["picture_mapped"], f"No decoded GTK frame: {stage}")
    seek_requests, seek_settled = all_events("media-seek-request"), all_events("media-seek-settled")
    require([entry["kind"] for entry in seek_requests] == ["audio", "video"]
            and [entry["kind"] for entry in seek_settled] == ["audio", "video"], "Expected two completed seeks")
    for index, (request, settled) in enumerate(zip(seek_requests, seek_settled)):
        require(request["accepted"] and request["target_ms"] == 5000 and 0 <= request["from_ms"] <= 1500
                and 4900 <= settled["position_ms"] <= 5650 and events.index(samples[index * 2]) < events.index(request)
                < events.index(settled) < events.index(samples[index * 2 + 1]), "Incorrect seek sequence")
    failure = single("media-error")
    require(failure["kind"] == "corrupt" and failure["domain"] == "gst-stream-error-quark" and failure["code"] > 0
            and events.index(samples[1]) < events.index(opened[1]) < events.index(failure)
            < events.index(opened[2]) < events.index(samples[2]), "Missing engine failure or recovery")
    teardown = all_events("media-pipeline-null")
    require([(entry["kind"], entry["reason"]) for entry in teardown] ==
            [("audio", "fixture-switch"), ("corrupt", "error"), ("video", "window-close")]
            and all(item["clean"] and item["after"] == "null" and item["pending"] == "void-pending" for item in teardown),
            "Pipelines did not return to NULL")
    require(single("media-probe-complete")["passed"] and not all_events("media-probe-failed"), "Unsuccessful fixture probe")
    require(events[-3:] == [single("window-close"), teardown[-1], single("app-exit")]
            and events[-3]["pending_media"] and teardown[-1]["before"] == "playing" and events[-1]["status"] == 0,
            "Did not exit cleanly through ordinary GTK Close during playback")
    digests = dict(line.split()[::-1] for line in (media / "SHA256SUMS").read_text(encoding="utf-8").splitlines())
    fixtures = {}
    for label in ("tone.flac", "marker.webm", "corrupt.webm"):
        data = (media / label).read_bytes()
        digest = sha256(data).hexdigest()
        require(digest == digests[label], f"Changed fixture: {label}")
        fixtures[label] = {"bytes": len(data), "sha256": digest}
    return {"passed": True, "pid": start["pid"], "gtk": start["gtk"], "samples": samples,
            "seek_requests": seek_requests, "seek_settled": seek_settled, "fixture_error": failure,
            "teardown": teardown, "app_exit": events[-1]["status"], "fixtures": fixtures}


if __name__ == "__main__":
    print(json.dumps(verify(Path(sys.argv[1]), Path(sys.argv[2])), indent=2))
