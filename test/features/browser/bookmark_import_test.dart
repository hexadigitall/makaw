import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/storage/bookmark_service.dart';
import 'package:makaw/features/browser/data/services/import_service.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('bookmark HTML import persists, surfaces, and dedupes by URL', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, v) async {
          await db.execute('''
            CREATE TABLE bookmark_folders (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              parent_id INTEGER,
              sort_order INTEGER DEFAULT 0,
              created_at TEXT NOT NULL
            )''');
          await db.execute('''
            CREATE TABLE bookmarks (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              title TEXT NOT NULL,
              url TEXT NOT NULL UNIQUE,
              folder_id INTEGER,
              favicon_url TEXT,
              tags TEXT,
              notes TEXT,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              FOREIGN KEY (folder_id) REFERENCES bookmark_folders(id) ON DELETE SET NULL
            )''');
        },
      ),
    );
    addTearDown(db.close);
    BookmarkService.init(db);

    const html = '''
<DL><p><DT><A HREF="https://example.org/one">First <b>Link</b> &amp; Title</A>
<DT><A HREF="https://example.org/two"></A>
<DT><A HREF="ftp://example.org/skip">Skip Me</A>
''';

    final first = await ImportService().importBookmarksHtml(html);
    expect(first.bookmarksImported, 2);

    final all = await BookmarkService.getAll();
    expect(all.map((b) => b.url), containsAll([
      'https://example.org/one',
      'https://example.org/two',
    ]));
    expect(
      all.firstWhere((b) => b.url.endsWith('/one')).title,
      'First Link & Title',
    );
    // Empty anchor text falls back to the host.
    expect(
      all.firstWhere((b) => b.url.endsWith('/two')).title,
      'example.org',
    );

    final second = await ImportService().importBookmarksHtml(html);
    expect(second.bookmarksImported, 0);
    expect((await BookmarkService.getAll()).length, 2);
  });
}
