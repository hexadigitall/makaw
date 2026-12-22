import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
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
  group('PasswordService external picker lease & vault utilities', () {
    test('external picker lease prevents lockOnBackground while explicit lock() still locks', () async {
      final storage = _InMemorySecureStorage();
      final vault = PasswordService(storage: storage);
      await vault.setPin('2580');
      expect(vault.isLocked, isFalse);

      // Without a lease, moving to background locks immediately.
      vault.lockOnBackground();
      expect(vault.isLocked, isTrue);

      await vault.unlockWithPin('2580');
      expect(vault.isLocked, isFalse);

      // During an active external picker lease, backgrounding preserves unlock.
      final picked = await vault.runWithExternalPickerLease(() async {
        expect(vault.hasActiveExternalPickerLease, isTrue);
        vault.lockOnBackground();
        expect(vault.isLocked, isFalse);
        return 'picked.csv';
      });
      expect(picked, 'picked.csv');
      expect(vault.hasActiveExternalPickerLease, isFalse);
      expect(vault.isLocked, isFalse);

      // Subsequent background transition after picker finishes locks normally.
      vault.lockOnBackground();
      expect(vault.isLocked, isTrue);

      // Unconditional lock() overrides even an active lease (fail-closed safety).
      await vault.unlockWithPin('2580');
      await vault.runWithExternalPickerLease(() async {
        vault.lock();
        expect(vault.isLocked, isTrue);
      });
      expect(vault.isLocked, isTrue);
    });

    test('changePin validates current PIN, enforces length >= 4, and updates secret', () async {
      final storage = _InMemorySecureStorage();
      final vault = PasswordService(storage: storage);
      await vault.setPin('1234');

      expect(await vault.changePin('0000', '9876'), isFalse);
      expect(await vault.changePin('1234', '9876'), isTrue);

      vault.lock();
      expect(await vault.unlockWithPin('1234'), isFalse);
      expect(await vault.unlockWithPin('9876'), isTrue);

      expect(
        () => vault.changePin('9876', '12'),
        throwsArgumentError,
      );
    });

    test('generateStrongPassword and analyzeHealth enforce strong entropy & reuse checks', () async {
      final generated = PasswordService.generateStrongPassword(
        length: 20,
        includeSymbols: true,
      );
      expect(generated.length, 20);
      expect(RegExp(r'[A-Z]').hasMatch(generated), isTrue);
      expect(RegExp(r'[a-z]').hasMatch(generated), isTrue);
      expect(RegExp(r'[0-9]').hasMatch(generated), isTrue);
      expect(RegExp(r'[!@#$%^&*()\-_=+?]').hasMatch(generated), isTrue);

      final storage = _InMemorySecureStorage();
      final vault = PasswordService(storage: storage);
      await vault.setPin('4444');
      await vault.save('https://alpha.example', 'u1', 'short');
      await vault.save('https://beta.example', 'u2', 'SharedStrongPass!9');
      await vault.save('https://gamma.example', 'u3', 'SharedStrongPass!9');
      await vault.save('https://delta.example', 'u4', 'UniqueVeryStrong!99');

      final entries = await vault.getAll();
      final health = PasswordService.analyzeHealth(entries);
      expect(health.weakCount, 1);
      expect(health.reusedCount, 2);
    });
  });

  group('ImportService multi-browser CSV import, conflict policy & export round-trip', () {
    test('parses Chrome, Firefox, Bitwarden, Safari headers with BOM, quotes and multiline notes', () {
      const chromeCsv =
          '\uFEFFname,url,username,password,note\r\n'
          'Internal,chrome://settings,admin,secret,\r\n'
          '"Acme, Corp",https://portal.acme.com/login,alice,"p@ss""word,1","line 1\nline 2"\r\n'
          'About,about:blank,bob,skipme,\r\n';
      final chromeParsed = ImportService.parsePasswordsCsv(chromeCsv);
      expect(chromeParsed.validRows.length, 1);
      expect(chromeParsed.validRows.first.domain, 'portal.acme.com');
      expect(chromeParsed.validRows.first.username, 'alice');
      expect(chromeParsed.validRows.first.password, 'p@ss"word,1');

      const firefoxCsv =
          'url,username,password,httpRealm,formActionOrigin,guid\n'
          'https://auth.mozilla.org,fox@dev,FirePass!88,,https://auth.mozilla.org,{123}\n';
      final firefoxParsed = ImportService.parsePasswordsCsv(firefoxCsv);
      expect(firefoxParsed.validRows.single.domain, 'auth.mozilla.org');
      expect(firefoxParsed.validRows.single.username, 'fox@dev');

      const bitwardenCsv =
          'folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password\n'
          ',0,login,Vault,, ,0,https://bank.example.org,owner,BitPass#77\n';
      final bwParsed = ImportService.parsePasswordsCsv(bitwardenCsv);
      expect(bwParsed.validRows.single.domain, 'bank.example.org');
      expect(bwParsed.validRows.single.password, 'BitPass#77');

      const safariCsv =
          'Title,URL,Username,Password,Notes,OTPAuth\n'
          'Cloud,https://icloud.example.net,me@mac.com,Saf!Pass12,,\n';
      final safariParsed = ImportService.parsePasswordsCsv(safariCsv);
      expect(safariParsed.validRows.single.domain, 'icloud.example.net');
      expect(safariParsed.validRows.single.password, 'Saf!Pass12');
    });

    test('imports batches respecting skip vs update conflict modes and exports RFC 4180 round-trip CSV', () async {
      final storage = _InMemorySecureStorage();
      final vault = PasswordService(storage: storage);
      final importer = ImportService(passwords: vault);
      await vault.setPin('3579');

      await vault.save('https://github.com/login', 'dev@makaw.io', 'OldSecret!1');

      const incomingCsv =
          'name,url,username,password,note\n'
          'GitHub,https://github.com/login,dev@makaw.io,NewSecret!2,updated\n'
          'GitLab,https://gitlab.com/users/sign_in,dev@makaw.io,LabSecret!3,new\n';

      // Default mode skips existing domain + username conflicts.
      final skipRes = await importer.importPasswordsCsv(
        incomingCsv,
        updateExisting: false,
      );
      expect(skipRes.passwordsImported, 1);
      expect(skipRes.updatedPasswords, 0);
      expect(skipRes.skippedPasswords, 1);
      var all = await vault.getAll();
      expect(
        all.firstWhere((e) => e.domain == 'github.com').password,
        'OldSecret!1',
      );

      // Overwrite mode updates existing entries when password differs.
      final updateRes = await importer.importPasswordsCsv(
        incomingCsv,
        updateExisting: true,
      );
      expect(updateRes.passwordsImported, 0);
      expect(updateRes.updatedPasswords, 1);
      expect(updateRes.skippedPasswords, 1);
      all = await vault.getAll();
      expect(
        all.firstWhere((e) => e.domain == 'github.com').password,
        'NewSecret!2',
      );

      // Export to directory & re-import into a clean second vault.
      final tmpDir = await Directory.systemTemp.createTemp('makaw_pw_export_');
      addTearDown(() async {
        if (tmpDir.existsSync()) await tmpDir.delete(recursive: true);
      });
      final exportedFile = await importer.exportPasswordsToDirectory(tmpDir);
      expect(exportedFile.existsSync(), isTrue);
      final exportedCsv = await exportedFile.readAsString();

      final vault2 = PasswordService(storage: _InMemorySecureStorage());
      final importer2 = ImportService(passwords: vault2);
      await vault2.setPin('6824');
      final roundTripRes = await importer2.importPasswordsCsv(exportedCsv);
      expect(roundTripRes.passwordsImported, 2);
      final reimported = await vault2.getAll();
      expect(
        reimported.firstWhere((e) => e.domain == 'github.com').password,
        'NewSecret!2',
      );
      expect(
        reimported.firstWhere((e) => e.domain == 'gitlab.com').password,
        'LabSecret!3',
      );
    });
  });
}
