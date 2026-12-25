"""Owned, synthetic fixture shared by the native Linux QA host and its tests."""

from hashlib import sha256
from http.cookies import CookieError, SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import stat

COOKIE = "makaw_da2"
VALUES = ("regular-fixture", "private-fixture")
PAYLOAD = b"Makaw Linux WebKitGTK QA fixture\n" + bytes(range(256)) * 32
PAYLOAD_HASH = sha256(PAYLOAD).hexdigest()
PICKER_BYTES = b"Makaw native GTK file picker fixture\n"
PICKER_FILE = "picker-fixture.txt"
ATTACHMENT = "verified-fixture.bin"
ORIGIN = re.compile(r"http://127\.0\.0\.1:([1-9][0-9]{0,4})/")
PAGE = """<!doctype html>
<html lang="en"><meta charset="utf-8"><title>Makaw Browser QA fixture</title>
<h1>Makaw Browser QA fixture</h1>
<p>These values belong to the active test session only.</p>
<p>Cookie received by the server: <output id="cookie" data-value="@VALUE@">@LABEL@</output></p>
<p>Local storage: <output id="storage"></output></p>
<button id="regular">Write regular value</button>
<button id="private">Write private value</button>
<script>
const key = 'makaw_da2';
const stored = localStorage.getItem(key) || '';
document.querySelector('#storage').textContent = stored || '(empty)';
for (const type of ['regular', 'private']) {
  document.getElementById(type).onclick = () => {
    const value = type + '-fixture';
    document.cookie = key + '=' + value + '; Max-Age=86400; Path=/; SameSite=Strict';
    localStorage.setItem(key, value);
    location.reload();
  };
}
</script></html>"""


def fixture_cookie(header: str) -> str:
    cookies = SimpleCookie()
    try:
        cookies.load(header)
    except CookieError:
        return ""
    value = cookies[COOKIE].value if COOKIE in cookies else ""
    return value if value in VALUES else ""


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get("Host") != f"127.0.0.1:{self.server.server_port}":
            self.send_error(421)
            return
        if self.path == "/":
            value = fixture_cookie(self.headers.get("Cookie", ""))
            data = PAGE.replace("@VALUE@", value).replace("@LABEL@", value or "(empty)")
            self.send_fixture(data.encode(), "text/html; charset=utf-8")
        elif self.path == "/download":
            self.send_fixture(PAYLOAD, "application/octet-stream", 'attachment; filename="suggested-name.bin"')
        else:
            self.send_error(404)

    def send_fixture(self, data, content_type, disposition=None):
        self.send_response(200)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Type", content_type)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; frame-ancestors 'none'")
        self.send_header("Content-Length", str(len(data)))
        if disposition:
            self.send_header("Content-Disposition", disposition)
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *_args):
        pass  # Do not retain arbitrary local client headers or requested paths.


def owned_directory(path: Path) -> Path:
    if path.is_symlink():
        raise ValueError("The QA directory cannot be a symlink.")
    info = path.stat()
    if not stat.S_ISDIR(info.st_mode) or (os.name == "posix" and (
        info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) & 0o077
    )):
        raise ValueError("Use a private QA directory owned by the current user (mode 0700).")
    return path.resolve(strict=True)


def verified_file(path: Path, expected: bytes) -> bool:
    try:
        return (not path.is_symlink() and path.is_file() and path.stat().st_size == len(expected)
                and sha256(path.read_bytes()).digest() == sha256(expected).digest())
    except OSError:
        return False


def read_origin(root: Path) -> str:
    path = root / "fixture.json"
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 1024:
        raise ValueError("Missing or invalid fixture descriptor. Start the owned fixture first.")
    doc = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(doc, dict):
        raise ValueError("Invalid fixture descriptor.")
    origin = doc.get("origin")
    match = ORIGIN.fullmatch(origin) if isinstance(origin, str) else None
    if not match or int(match[1]) > 65535 or doc.get("attachment_sha256") != PAYLOAD_HASH:
        raise ValueError("The fixture must use the exact loopback origin and attachment digest.")
    if not verified_file(root / PICKER_FILE, PICKER_BYTES):
        raise ValueError("Missing or changed native picker fixture.")
    return origin


def serve(directory: Path) -> None:
    root = owned_directory(directory)
    if any(root.iterdir()):
        raise ValueError("Start the fixture in an empty disposable directory.")
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        with (root / PICKER_FILE).open("xb") as output:
            output.write(PICKER_BYTES)
        origin = f"http://127.0.0.1:{server.server_port}/"
        temporary = root / "fixture.tmp"
        with temporary.open("x", encoding="utf-8") as output:
            json.dump({"origin": origin, "attachment_sha256": PAYLOAD_HASH}, output)
        temporary.rename(root / "fixture.json")
        print(f"Fixture ready: {origin}", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
