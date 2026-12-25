"""Read SQLite QA fixtures independently of the app. Only seed writes a synthetic row."""
import argparse
import json
from pathlib import Path
import sqlite3

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('run', type=Path)
parser.add_argument('file', type=Path)
parser.add_argument('mode', choices=('seed', 'session', 'reader'))
args = parser.parse_args()
root, file = args.run.resolve(strict=True), args.file.resolve(strict=True)
if not root.is_relative_to(Path('D:/Makaw-QA')) or not file.is_relative_to(root):
    raise SystemExit('Use a disposable QA run profile.')
if file.name != ('browser-session.db' if args.mode == 'session' else 'makaw.db'):
    raise SystemExit('Wrong database name.')
mode = 'rw' if args.mode == 'seed' else 'ro'
with sqlite3.connect(file.as_uri() + f'?mode={mode}', uri=True) as db:
    if args.mode == 'seed':
        db.executescript("CREATE TABLE qa_unrelated (marker TEXT); INSERT INTO qa_unrelated VALUES ('must remain');")
    rows = {'integrity': db.execute('PRAGMA quick_check').fetchone()[0], 'version': db.execute('PRAGMA user_version').fetchone()[0]}
    if args.mode == 'session':
        rows['session'] = json.loads(db.execute('SELECT payload FROM browser_session WHERE id=1').fetchone()[0])
    else:
        for table in ('reader_documents', 'reader_bookmarks', 'qa_unrelated'):
            rows[table] = db.execute('SELECT * FROM ' + table).fetchall()
    print(json.dumps(rows, sort_keys=True))
