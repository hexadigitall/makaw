import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/studio/data/ide_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ControlledSecureStorage extends FlutterSecureStorage {
  _ControlledSecureStorage([Map<String, String>? initial])
    : data = Map<String, String>.from(initial ?? {});

  final Map<String, String> data;
  bool failWrite = false;
  bool failRead = false;
  bool corruptReadback = false;

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failRead) {
      throw PlatformException(code: 'READ_FAIL', message: 'Simulated read fail');
    }
    if (corruptReadback && data.containsKey(key)) {
      return 'mismatched-value';
    }
    return data[key];
  }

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
    if (failWrite) {
      throw PlatformException(
        code: 'WRITE_FAIL',
        message: 'Simulated write fail',
      );
    }
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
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
    data.remove(key);
  }
}

void main() {
  test(
    'IdeSettingsStore migrates legacy GitHub token out of SharedPreferences into secure storage',
    () async {
      SharedPreferences.setMockInitialValues({
        IdeSettingsStore.prefsKey: jsonEncode({
          'gitName': 'Dev One',
          'gitEmail': 'dev@example.test',
          'githubToken': 'ghp_synthetic_legacy_token_1234',
          'recentFolders': ['/tmp/proj'],
        }),
      });
      FlutterSecureStorage.setMockInitialValues({});

      final loaded = await IdeSettingsStore.load();
      expect(loaded.gitName, 'Dev One');
      expect(loaded.gitEmail, 'dev@example.test');
      expect(loaded.recentFolders, ['/tmp/proj']);
      expect(loaded.githubToken, 'ghp_synthetic_legacy_token_1234');

      // Token must be removed from plain SharedPreferences after verified migration.
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(IdeSettingsStore.prefsKey) ?? '';
      expect(raw, contains('Dev One'));
      expect(raw, isNot(contains('ghp_synthetic_legacy_token_1234')));
      expect(raw, isNot(contains('githubToken')));
      expect(
        await const FlutterSecureStorage().read(
          key: IdeSettingsStore.tokenStorageKey,
        ),
        'ghp_synthetic_legacy_token_1234',
      );
    },
  );

  test(
    'IdeSettingsStore preserves legacy prefs token if secure storage write or verification fails',
    () async {
      const legacyToken = 'ghp_synthetic_keep_on_failure';
      SharedPreferences.setMockInitialValues({
        IdeSettingsStore.prefsKey: jsonEncode({
          'gitName': 'Dev Safe',
          'githubToken': legacyToken,
        }),
      });

      final failingWriteStorage = _ControlledSecureStorage()..failWrite = true;
      final first = await IdeSettingsStore.load(
        secureStorage: failingWriteStorage,
      );
      expect(first.githubToken, legacyToken);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString(IdeSettingsStore.prefsKey),
        contains(legacyToken),
      );

      final badReadbackStorage = _ControlledSecureStorage()
        ..corruptReadback = true;
      final second = await IdeSettingsStore.load(
        secureStorage: badReadbackStorage,
      );
      expect(second.githubToken, legacyToken);
      expect(
        prefs.getString(IdeSettingsStore.prefsKey),
        contains(legacyToken),
      );
    },
  );

  test(
    'IdeSettingsStore.save writes githubToken only to secure storage and never falls back to prefs',
    () async {
      SharedPreferences.setMockInitialValues({});
      final storage = _ControlledSecureStorage();

      final settings = IdeSettings(
        gitName: 'Dev Two',
        gitEmail: 'two@example.test',
        githubToken: 'ghp_synthetic_new_token_5678',
      );
      await IdeSettingsStore.save(settings, secureStorage: storage);

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(IdeSettingsStore.prefsKey) ?? '';
      expect(raw, contains('Dev Two'));
      expect(raw, isNot(contains('ghp_synthetic_new_token_5678')));
      expect(raw, isNot(contains('githubToken')));
      expect(
        storage.data[IdeSettingsStore.tokenStorageKey],
        'ghp_synthetic_new_token_5678',
      );

      // Clearing token removes it from secure storage too.
      settings.githubToken = '';
      await IdeSettingsStore.save(settings, secureStorage: storage);
      expect(storage.data.containsKey(IdeSettingsStore.tokenStorageKey), isFalse);

      // Failed secure storage write never falls back to plain SharedPreferences.
      storage.failWrite = true;
      settings.githubToken = 'ghp_synthetic_never_plaintext';
      await IdeSettingsStore.save(settings, secureStorage: storage);
      final rawAfterFail = prefs.getString(IdeSettingsStore.prefsKey) ?? '';
      expect(rawAfterFail, isNot(contains('ghp_synthetic_never_plaintext')));
      expect(rawAfterFail, isNot(contains('githubToken')));
    },
  );
}
