"""Explicit fixture launcher for the installable GTK proof. No user profile is used."""

import argparse
import os
from pathlib import Path
import sys

from fixture import owned_directory, read_origin, serve


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("serve", help="start the owned loopback fixture").add_argument("directory", type=Path)
    app = sub.add_parser("open", help="open the native proof against the running fixture")
    app.add_argument("directory", type=Path)
    app.add_argument("--probe", choices=("seed", "reopen", "media"), help="run explicit automation against synthetic data")
    app.add_argument("--mpris", action="store_true", help="export the fixture transport on the session bus")
    app.add_argument("--start-media", choices=("audio", "video"), help="select a packaged fixture at launch for D-Bus QA")
    args = parser.parse_args()
    if args.command == "open" and ((args.start_media and not args.mpris) or (args.mpris and args.probe)):
        app.error("--start-media requires --mpris; --mpris cannot be combined with --probe")
    os.umask(0o077)
    try:
        if args.command == "serve":
            serve(args.directory)
            return 0
        import fcntl
        from shell import run_window

        root = owned_directory(args.directory)
        origin = read_origin(root)
        with os.fdopen(os.open(root / "app.lock", os.O_CREAT | os.O_NOFOLLOW | os.O_RDWR, 0o600), "r+") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError as ex:
                raise ValueError("Close the other QA window using this directory first.") from ex
            return run_window(root, origin, args.probe, mpris=args.mpris, start_media=args.start_media)
    except (OSError, ValueError, ImportError) as ex:
        print(f"Makaw Linux Desktop QA: {ex}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
