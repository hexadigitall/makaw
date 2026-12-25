"""Disposable loopback-only HTTP fixture for the Windows DA1 package proof."""

import hashlib
import html
from http.cookies import CookieError, SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import sys
import time
from urllib.parse import urlsplit


PAYLOAD = b"Makaw WebView2 fixture\n" + bytes(range(256)) * 32
COOKIE = "makaw_da1"


class FixtureHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        route = urlsplit(self.path).path
        if route == "/state":
            cookies = SimpleCookie()
            try:
                cookies.load(self.headers.get("Cookie", ""))
            except CookieError:
                cookies.clear()
            value = cookies[COOKIE].value if COOKIE in cookies else ""
            report = html.escape(value) if value in ("regular-fixture", "private-fixture", "http-control") else ""
            body = f"""<!doctype html><html lang="en"><meta charset="utf-8">
<title>Makaw WebView2 fixture</title><h1>Makaw WebView2 fixture</h1>
<p>Cookie received by the server: <output id="cookie">{report}</output></p>
<a id="download" href="/download">Download fixture</a></html>""".encode()
            self.send_fixture(body, "text/html; charset=utf-8")
        elif route == "/download":
            self.send_fixture(PAYLOAD, "application/octet-stream", 'attachment; filename="suggested-name.bin"')
        else:
            self.send_error(404)

    def send_fixture(self, data, content_type, disposition=None):
        self.send_response(200)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Type", content_type)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Length", str(len(data)))
        if disposition:
            self.send_header("Content-Disposition", disposition)
        self.end_headers()
        self.wfile.write(data)


def main():
    output = Path(sys.argv[1]).resolve(strict=True)
    (output / "fixture-source.bin").write_bytes(PAYLOAD)
    with ThreadingHTTPServer(("127.0.0.1", 0), FixtureHandler) as server:
        server.timeout = 0.25
        descriptor = output / "fixture.json"
        temporary = descriptor.with_suffix(".tmp")
        temporary.write_text(json.dumps({
            "origin": f"http://127.0.0.1:{server.server_port}/",
            "sha256": hashlib.sha256(PAYLOAD).hexdigest(),
            "size": len(PAYLOAD),
            "pid": os.getpid(),
        }), encoding="utf-8")
        temporary.replace(descriptor)
        deadline = time.monotonic() + 180
        while time.monotonic() < deadline and not (output / "stop-fixture").exists():
            server.handle_request()


if __name__ == "__main__":
    main()
