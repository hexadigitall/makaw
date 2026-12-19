import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/application/password_fill_policy.dart';
import 'package:makaw/features/browser/data/services/password_service.dart';

class _MemorySecureStorage extends FlutterSecureStorage {
  _MemorySecureStorage([Map<String, String>? initial])
    : data = Map<String, String>.from(initial ?? const {});

  final Map<String, String> data;

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => data[key];

  @override
  Future<Map<String, String>> readAll({
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => Map<String, String>.from(data);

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
  group('Chrome-style save offer decision', () {
    test('offers save for a new pair, update for a changed password', () {
      expect(
        PasswordFillPolicy.decideSaveOffer(
          neverSave: false,
          username: 'student@uni.edu',
          password: 'new-pass',
          savedPasswordForUsername: null,
        ),
        SaveLoginOfferKind.save,
      );
      expect(
        PasswordFillPolicy.decideSaveOffer(
          neverSave: false,
          username: 'student@uni.edu',
          password: 'new-pass',
          savedPasswordForUsername: 'old-pass',
        ),
        SaveLoginOfferKind.update,
      );
    });

    test('no offer for identical, never-save, or incomplete pairs', () {
      expect(
        PasswordFillPolicy.decideSaveOffer(
          neverSave: false,
          username: 'student@uni.edu',
          password: 'same-pass',
          savedPasswordForUsername: 'same-pass',
        ),
        SaveLoginOfferKind.none,
      );
      expect(
        PasswordFillPolicy.decideSaveOffer(
          neverSave: true,
          username: 'student@uni.edu',
          password: 'new-pass',
          savedPasswordForUsername: null,
        ),
        SaveLoginOfferKind.none,
      );
      expect(
        PasswordFillPolicy.decideSaveOffer(
          neverSave: false,
          username: '  ',
          password: 'new-pass',
          savedPasswordForUsername: null,
        ),
        SaveLoginOfferKind.none,
      );
      expect(
        PasswordFillPolicy.decideSaveOffer(
          neverSave: false,
          username: 'student@uni.edu',
          password: '',
          savedPasswordForUsername: null,
        ),
        SaveLoginOfferKind.none,
      );
    });
  });

  group('login submit observer script', () {
    final script = PasswordFillPolicy.buildLoginSubmitObserverScript();

    test('reports submit intent without credential channels or values', () {
      expect(script, contains('MakawLoginSubmitted'));
      expect(script, contains("addEventListener('submit'"));
      expect(script, contains("addEventListener('click'"));
      expect(script, contains('current-password'));
      expect(script, isNot(contains('password-save')));
      expect(script, isNot(contains('password-autofill')));
      expect(script, isNot(contains('PasswordSaveChannel')));
      expect(script, isNot(contains('PasswordAutofillChannel')));
    });
  });

  group('password session model', () {
    test('no PIN: autofill lookup auto-opens and returns saved pairs', () async {
      final svc = PasswordService(storage: _MemorySecureStorage());
      await svc.openSession();
      await svc.save('https://my.uopeople.edu/login', 'student', 's3cret');
      svc.lock();

      final found = await svc.getForVerifiedHttpsOrigin(
        'https://my.uopeople.edu/login',
      );
      expect(found.map((e) => e.username), ['student']);
      expect(svc.isUnlocked, isTrue);
    });

    test('PIN set: lookup stays fail-closed until session opens', () async {
      final storage = _MemorySecureStorage();
      final svc = PasswordService(storage: storage);
      await svc.setPin('2580');
      await svc.save('https://example.com/login', 'user', 'pw-user');
      svc.lock();

      await expectLater(
        svc.getForVerifiedHttpsOrigin('https://example.com/login'),
        throwsA(isA<PasswordVaultLockedException>()),
      );

      // Simulates biometric/device success in the browser flow.
      await svc.openSession();
      final found = await svc.getForVerifiedHttpsOrigin(
        'https://example.com/login',
      );
      expect(found.single.username, 'user');
    });

    test('PIN is stored hashed, legacy plaintext still verifies and migrates', () async {
      final storage = _MemorySecureStorage({
        PasswordService.pinStorageKey: '2580',
      });
      final svc = PasswordService(storage: storage);

      expect(await svc.unlockWithPin('0000'), isFalse);
      expect(await svc.unlockWithPin('2580'), isTrue);
      final stored = storage.data[PasswordService.pinStorageKey]!;
      expect(stored.startsWith('v2:'), isTrue);
      expect(stored, isNot(contains('2580')));

      svc.lock();
      expect(await svc.unlockWithPin('2580'), isTrue);
    });

    test('removePin requires the current PIN and keeps the session', () async {
      final svc = PasswordService(storage: _MemorySecureStorage());
      await svc.setPin('2580');
      expect(await svc.removePin('0000'), isFalse);
      expect(await svc.hasPin(), isTrue);
      expect(await svc.removePin('2580'), isTrue);
      expect(await svc.hasPin(), isFalse);
      expect(svc.isUnlocked, isTrue);
    });
  });
}
