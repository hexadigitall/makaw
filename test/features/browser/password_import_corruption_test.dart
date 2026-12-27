import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/application/password_fill_policy.dart';
import 'package:makaw/features/browser/data/services/import_service.dart';
import 'package:makaw/features/browser/data/services/password_service.dart';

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
  group('CSV import column mapping (Windows 3.15.0 corruption class)', () {
    test('Chrome name column is never treated as username', () {
      const csv = 'name,url,username,password,note\n'
          'learn.uopeople.edu,https://learn.uopeople.edu/d2l/login,student@uopeople.edu,Secret!9,\n';
      final parsed = ImportService.parsePasswordsCsv(csv);
      expect(parsed.validRows.single.username, 'student@uopeople.edu');
      expect(parsed.validRows.single.password, 'Secret!9');
    });

    test('Bitwarden login_uri column is never treated as username', () {
      const csv =
          'folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password\n'
          ',0,login,Bank,, ,0,https://bank.example.org,owner,BitPass#77\n';
      final parsed = ImportService.parsePasswordsCsv(csv);
      expect(parsed.validRows.single.username, 'owner');
      expect(parsed.validRows.single.password, 'BitPass#77');
    });

    test('rows whose username is the hostname/URL are skipped', () {
      const csv = 'name,url,username,password,note\n'
          'learn.uopeople.edu,https://learn.uopeople.edu/d2l/login,learn.uopeople.edu,Secret!9,\n'
          'portal,https://portal.uopeople.edu/login,https://portal.uopeople.edu/login,Secret!9,\n'
          'ok,https://example.com/login,realuser,Secret!9,\n';
      final parsed = ImportService.parsePasswordsCsv(csv);
      expect(parsed.validRows.length, 1);
      expect(parsed.validRows.single.username, 'realuser');
      expect(parsed.skippedInvalid, 2);
    });

    test('isCorruptUsername guards', () {
      expect(
        PasswordService.isCorruptUsername(
          'learn.uopeople.edu',
          url: 'https://learn.uopeople.edu/d2l/login',
          domain: 'learn.uopeople.edu',
        ),
        isTrue,
      );
      expect(
        PasswordService.isCorruptUsername('https://x.com/login'),
        isTrue,
      );
      expect(
        PasswordService.isCorruptUsername(
          'student@uopeople.edu',
          url: 'https://learn.uopeople.edu/d2l/login',
          domain: 'learn.uopeople.edu',
        ),
        isFalse,
      );
      // A username that merely resembles a domain stays valid.
      expect(
        PasswordService.isCorruptUsername(
          'uopeople.edu@student',
          url: 'https://learn.uopeople.edu/d2l/login',
        ),
        isFalse,
      );
    });
  });

  group('importBatch corrupt-sibling cleanup', () {
    test('clean row replaces corrupt hostname-username sibling', () async {
      final storage = _InMemorySecureStorage();
      final vault = PasswordService(storage: storage);
      final importer = ImportService(passwords: vault);
      await vault.setPin('1357');

      // Seed the corrupt entry the old importer would have produced.
      await vault.save(
        'https://learn.uopeople.edu/d2l/login',
        'learn.uopeople.edu',
        'CorruptPass!1',
      );

      const csv = 'name,url,username,password,note\n'
          'UoPeople,https://learn.uopeople.edu/d2l/login,student@uopeople.edu,RealPass!9,\n';
      final result = await importer.importPasswordsCsv(csv);
      expect(result.passwordsImported, 1);

      final entries = await vault.getAll();
      final forDomain = entries
          .where((e) => e.domain.toLowerCase() == 'learn.uopeople.edu')
          .toList();
      expect(forDomain.length, 1);
      expect(forDomain.single.username, 'student@uopeople.edu');
      expect(forDomain.single.password, 'RealPass!9');
    });
  });

  group('SPA (React/MUI) autofill script', () {
    test('fill script focuses fields and uses native value setter', () {
      final script = PasswordFillPolicy.buildUserInitiatedFillScript(
        username: 'student@uopeople.edu',
        password: 'Secret!9',
      );
      expect(script, contains('HTMLInputElement.prototype'));
      expect(script, contains('focus'));
      expect(script, contains('dispatchEvent'));
    });

    test('observer/finder scripts read label text for MUI fields', () {
      final observer = PasswordFillPolicy.buildPasswordFocusObserverScript();
      expect(observer, contains('labels'));
      expect(observer, contains('aria-labelledby'));
      // Late-autofocus re-check on DOM mutations (SPA focus after attach).
      expect(observer, contains('document.activeElement'));
    });
  });
}
