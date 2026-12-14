import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/storage/bookmark_service.dart';
import 'package:makaw/features/browser/data/services/import_service.dart';
import 'package:makaw/features/browser/data/services/password_service.dart';
import 'package:makaw/features/manager/presentation/pages/passwords_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _BytesOnlyFilePicker extends FilePicker {
  _BytesOnlyFilePicker({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
  bool? lastWithData;
  String? lastType;
  List<String>? lastExtensions;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    lastWithData = withData;
    lastType = type.name;
    lastExtensions = allowedExtensions;
    return FilePickerResult([
      PlatformFile(name: name, size: bytes.length, bytes: bytes),
    ]);
  }
}

class _InMemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> store = <String, String>{};

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => store[key];

  @override
  Future<Map<String, String>> readAll({
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => Map<String, String>.from(store);

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      store.remove(key);
    } else {
      store[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    store.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'bookmark HTML picker uses bytes when Android returns no path and persists',
    () async {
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
<DL><p>
<DT><A HREF="https://bytes.example/one">Bytes One</A>
<DT><A HREF="https://bytes.example/two">Bytes Two</A>
</DL>
''';
      final picker = _BytesOnlyFilePicker(
        name: 'bookmarks.html',
        bytes: Uint8List.fromList(utf8.encode(html)),
      );
      FilePicker.platform = picker;

      final result = await ImportService().pickAndImportBookmarks();

      expect(picker.lastWithData, isTrue);
      expect(picker.lastType, 'custom');
      expect(picker.lastExtensions, containsAll(['html', 'htm']));
      expect(result.bookmarksImported, 2);
      final all = await BookmarkService.getAll();
      expect(
        all.map((bookmark) => bookmark.url),
        containsAll([
          'https://bytes.example/one',
          'https://bytes.example/two',
        ]),
      );
      expect(
        all.firstWhere((bookmark) => bookmark.url.endsWith('/one')).title,
        'Bytes One',
      );
    },
  );

  testWidgets(
    'password CSV picker uses bytes when Android returns no path and entries surface',
    (tester) async {
      final vault = PasswordService(storage: _InMemorySecureStorage());
      await vault.setPin('3579');

      const csv =
          'name,url,username,password,note\n'
          'GitHub,https://github.com/login,dev@makaw.io,ByteSecret!1,new\n'
          'GitLab,https://gitlab.com/users/sign_in,dev@makaw.io,ByteSecret!2,new\n';
      final picker = _BytesOnlyFilePicker(
        name: 'passwords.csv',
        bytes: Uint8List.fromList(utf8.encode(csv)),
      );
      FilePicker.platform = picker;

      final result = await ImportService(
        passwords: vault,
      ).pickAndImportPasswords();

      expect(picker.lastWithData, isTrue);
      expect(picker.lastType, 'custom');
      expect(picker.lastExtensions, containsAll(['csv', 'txt']));
      expect(result.passwordsImported, 2);
      final all = await vault.getAll();
      expect(
        all.map((entry) => entry.domain),
        containsAll(['github.com', 'gitlab.com']),
      );
      expect(
        all.firstWhere((entry) => entry.domain == 'github.com').password,
        'ByteSecret!1',
      );

      await tester.pumpWidget(
        MaterialApp(home: PasswordsPage(service: vault)),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('github.com'), findsOneWidget);
      expect(find.textContaining('gitlab.com'), findsOneWidget);
      expect(find.textContaining('dev@makaw.io'), findsNWidgets(2));
      expect(find.textContaining('ByteSecret!1'), findsNothing);
    },
  );
}
