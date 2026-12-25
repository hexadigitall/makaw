"""Independently check two app runs and the retained file against the HTTP source."""

from hashlib import sha256
import json
from pathlib import Path
import sys
from urllib.request import ProxyHandler, build_opener


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify(root):
    descriptor = json.loads((root / "fixture.json").read_text(encoding="utf-8"))
    origin = descriptor["origin"]
    logs = {}
    for trace in root.glob("app-*.jsonl"):
        events = [json.loads(line) for line in trace.read_text(encoding="utf-8").splitlines()]
        require(events and events[0]["event"] == "app-start", f"Missing app-start in {trace.name}")
        phase = events[0]["phase"]
        require(phase not in logs, f"Duplicate probe phase: {phase}")
        logs[phase] = events
    expected = {
        "seed": [("regular", ""), ("private", ""), ("regular", ""), ("regular", "regular-fixture"),
                 ("private", ""), ("private", "private-fixture"), ("regular", "regular-fixture")],
        "reopen": [("regular", "regular-fixture"), ("private", "")],
    }
    require(set(logs) == set(expected), "Expected distinct seed and reopen traces")
    require(len({events[0]["pid"] for events in logs.values()}) == 2, "Expected two app processes")
    cycles = {}
    for phase, events in logs.items():
        require(events[0]["origin"] == origin, "Origin changed during restart")
        flags = [(item["regular_ephemeral"], item["private_ephemeral"]) for item in events
                 if item["event"] == "sessions-created"]
        require(flags == [(False, True)], f"Wrong session types in {phase}")
        state = [(item["session"], item["cookie"], item["local_storage"]) for item in events
                 if item["event"] == "profile-state"]
        require(state == [(name, value, value) for name, value in expected[phase]], f"Wrong state sequence in {phase}")
        writes = [item for item in events if item["event"] == "download-verified"]
        require(len(writes) == (1 if phase == "seed" else 0), f"Unexpected downloads in {phase}")
        blocks = [item["reason"] for item in events if item["event"] == "download-blocked"]
        require(blocks == (["private", "existing"] if phase == "seed" else []), "Download guards did not run")
        require([item.get("passed") for item in events if item["event"] == "probe-complete"] == [True],
                f"Incomplete probe in {phase}")
        require([item["event"] for item in events[-2:]] == ["window-close", "app-exit"] and events[-1]["status"] == 0,
                f"Unclean exit in {phase}")
        cycles[phase] = {"pid": events[0]["pid"], "gtk": events[0]["gtk"], "webkit": events[0]["webkit"],
                         "state_checks": len(state), "app_exit": events[-1]["status"]}
    saved = root / "downloads" / "verified-fixture.bin"
    require(sorted(item.name for item in saved.parent.iterdir()) == [saved.name], "Unexpected download outputs")
    with build_opener(ProxyHandler({})).open(origin + "download", timeout=5) as response:
        source = response.read(65536)
        require(response.headers["Content-Disposition"] == 'attachment; filename="suggested-name.bin"',
                "The fixture did not offer the expected download response")
    existing = saved.read_bytes()
    digest = sha256(source).hexdigest()
    require(existing == source and digest == descriptor["attachment_sha256"], "Saved bytes differ from the source")
    return {"passed": True, "origin": origin, "cycles": cycles, "attachment_bytes": len(existing),
            "attachment_sha256": digest}


if __name__ == "__main__":
    print(json.dumps(verify(Path(sys.argv[1])), indent=2))
