"""Portable checks: not a substitute for testing the GTK/WebKit package."""

import http.client
import json
from pathlib import Path
import sys
import tempfile
import threading
import unittest
from http.server import ThreadingHTTPServer

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "app"))
from fixture import Handler, PAYLOAD, PAYLOAD_HASH, PICKER_BYTES, PICKER_FILE, read_origin, fixture_cookie, verified_file


class FixtureTests(unittest.TestCase):
    def test_cookie_echo_is_bounded_to_the_two_synthetic_values(self):
        self.assertEqual(fixture_cookie("makaw_da2=regular-fixture"), "regular-fixture")
        self.assertEqual(fixture_cookie("makaw_da2=private-fixture"), "private-fixture")
        self.assertEqual(fixture_cookie("makaw_da2=unrelated"), "")
        self.assertEqual(fixture_cookie(""), "")

    def test_descriptor_rejects_other_origins_and_digests(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / PICKER_FILE).write_bytes(PICKER_BYTES)
            origin = "http://127.0.0.1:8325/"
            descriptor = root / "fixture.json"
            descriptor.write_text(json.dumps({"origin": origin, "attachment_sha256": PAYLOAD_HASH}), encoding="utf-8")
            self.assertEqual(read_origin(root), origin)
            for bad in ("http://localhost:8325/", "https://127.0.0.1:8325/", "http://127.0.0.1:65536/",
                        "http://127.0.0.1:8325/not-home", "http://127.0.0.1:8325/?next=other"):
                descriptor.write_text(json.dumps({"origin": bad, "attachment_sha256": PAYLOAD_HASH}), encoding="utf-8")
                with self.subTest(bad=bad), self.assertRaises(ValueError):
                    read_origin(root)
            descriptor.write_text(json.dumps({"origin": origin, "attachment_sha256": "wrong"}), encoding="utf-8")
            with self.assertRaises(ValueError):
                read_origin(root)

    def test_content_validation_retains_changed_file(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "fixture.bin"
            self.assertFalse(verified_file(path, PAYLOAD))
            path.write_bytes(b"x" + PAYLOAD[1:])
            self.assertFalse(verified_file(path, PAYLOAD))
            self.assertEqual(path.read_bytes(), b"x" + PAYLOAD[1:])
            path.write_bytes(PAYLOAD)
            self.assertTrue(verified_file(path, PAYLOAD))

    def test_actual_loopback_routes_and_attachment(self):
        with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
            worker = threading.Thread(target=server.serve_forever)
            worker.start()
            try:
                conn = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=5)
                try:
                    conn.request("GET", "/", headers={"Cookie": "makaw_da2=private-fixture"})
                    response = conn.getresponse()
                    self.assertEqual(response.status, 200)
                    self.assertIn(b'data-value="private-fixture"', response.read())
                    conn.request("GET", "/download")
                    response = conn.getresponse()
                    self.assertEqual(response.getheader("Content-Disposition"), 'attachment; filename="suggested-name.bin"')
                    self.assertEqual(response.read(), PAYLOAD)
                    conn.request("GET", "/", headers={"Host": "other.invalid"})
                    response = conn.getresponse()
                    self.assertEqual(response.status, 421)
                    response.read()
                    conn.request("GET", "/missing")
                    response = conn.getresponse()
                    self.assertEqual(response.status, 404)
                    response.read()
                finally:
                    conn.close()
            finally:
                server.shutdown()
                worker.join()


if __name__ == "__main__":
    unittest.main()
