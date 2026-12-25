"""Serve synthetic pages on an ephemeral loopback socket only."""
import argparse
from html import escape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import os
from threading import Lock
from time import sleep


ATTACHMENT = b'Owned test-only attachment.\n'
SLOW_ATTACHMENT = bytes(range(256)) * 4096


def page(title, body):
    return f'<!doctype html><html lang="en"><title>{escape(title)}</title><meta charset="utf-8"><main><h1>{escape(title)}</h1>{body}</main></html>'.encode()


class OwnedPages(BaseHTTPRequestHandler):
    visits = 0
    ledger = None
    attachment_ledger = None
    ledger_lock = Lock()

    def note_attachment(self, event, written):
        if self.attachment_ledger is not None:
            with self.ledger_lock, self.attachment_ledger.open('a', encoding='utf-8') as log:
                log.write(json.dumps({'path': self.path, 'event': event, 'bytesWritten': written}) + '\n')

    def do_GET(self):
        status, kind, extra = 200, 'text/html; charset=utf-8', {}
        stream = None
        if self.path == '/alpha':
            OwnedPages.visits += 1
            content = page(f'Alpha page {OwnedPages.visits}', '<a href="/beta">Read Beta</a>')
        elif self.path == '/beta':
            content = page('Beta page', '<p>Second page in the same tab.</p>')
        elif self.path == '/query?code=owned-fixture':
            content = page('Query page', '<p>A synthetic query is outside the restore policy.</p>')
        elif self.path == '/gamma':
            content = page('Gamma page', '<p>Separate tab.</p>')
        elif self.path == '/attachment':
            kind, content = 'application/octet-stream', ATTACHMENT
            extra = {'Content-Disposition': 'attachment; filename="makaw-browser-fixture.txt"'}
        elif self.path == '/downloads':
            content = page('Owned Downloads page', '<ul><li><a href="/attachment">Known attachment</a></li>'
                           '<li><a href="/attachment-slow">Slow attachment</a></li>'
                           '<li><a href="/attachment-interrupt">Interrupted attachment</a></li></ul>')
        elif self.path in ('/attachment-slow', '/attachment-interrupt', '/attachment-conflict'):
            stem = self.path.removeprefix('/')
            kind, content = 'application/octet-stream', SLOW_ATTACHMENT
            extra = {'Content-Disposition': f'attachment; filename="makaw-{stem}.bin"'}
            stream = stem
        elif self.path == '/attachment-protected':
            kind, content = 'application/octet-stream', ATTACHMENT
            extra = {'Content-Disposition': 'attachment; filename="desktop.ini"'}
        elif self.path == '/redirect':
            status, extra, content = 302, {'Location': '/beta'}, b''
        elif self.path == '/missing':
            status, content = 404, page('No such fixture', '<p>Intentional failure.</p>')
        elif self.path == '/':
            content = page('Makaw Browser test pages', '<ul><li><a href="/alpha">Alpha</a></li><li><a href="/gamma">Gamma</a></li><li><a href="/missing">Missing page</a></li><li><a href="/attachment">Blocked download</a></li></ul>')
        else:
            status, content = 404, b''
        if self.ledger is not None:
            with self.ledger_lock, self.ledger.open('a', encoding='utf-8') as log:
                log.write(json.dumps({'path': self.path, 'status': status}) + '\n')
        self.send_response(status)
        self.send_header('Content-Type', kind)
        self.send_header('Content-Length', str(len(content)))
        self.send_header('Cache-Control', 'no-store')
        for field, value in extra.items():
            self.send_header(field, value)
        self.end_headers()
        written = 0
        try:
            if stream is None:
                self.wfile.write(content)
                written = len(content)
            else:
                # 1 MiB at ~48 KiB/s (or deliberately close after ~4 seconds).
                # Both the long transfer and the premature EOF are owned fixtures.
                count = 196608 if stream == 'attachment-interrupt' else len(content)
                for offset in range(0, count, 16384):
                    chunk = content[offset:offset+16384]
                    self.wfile.write(chunk)
                    self.wfile.flush()
                    written += len(chunk)
                    if offset == 0:
                        self.note_attachment('first-chunk', written)
                    sleep(0.32)
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
            pass  # Expected when the client cancels or rejects a fixture download.
        finally:
            if 'Content-Disposition' in extra:
                self.note_attachment('response-ended', written)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('run_directory', type=Path)
    parser.add_argument('--ledger', action='store_true', help='write a JSON-lines request log in the run directory')
    args = parser.parse_args()
    folder = args.run_directory.resolve(strict=True)
    if not folder.is_relative_to(Path('D:/Makaw-QA')):
        raise SystemExit('Use an existing D: QA directory.')
    if args.ledger:
        OwnedPages.ledger = folder / 'requests.jsonl'
        OwnedPages.ledger.touch(exist_ok=False)
        OwnedPages.attachment_ledger = folder / 'attachment-streams.jsonl'
        OwnedPages.attachment_ledger.touch(exist_ok=False)
    with ThreadingHTTPServer(('127.0.0.1', 0), OwnedPages) as fixture:
        endpoint = folder / 'fixture.json'
        with endpoint.open('x', encoding='utf-8') as ready:
            json.dump({'origin': f'http://127.0.0.1:{fixture.server_port}/', 'pid': os.getpid()}, ready)
        fixture.serve_forever()


if __name__ == '__main__':
    main()
