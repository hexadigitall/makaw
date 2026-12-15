import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_platform_interface/types/auth_messages.dart';
import 'package:makaw/core/services/privacy_gate_service.dart';
import 'package:makaw/features/browser/data/services/password_service.dart';

class _FakeAuth extends LocalAuthentication {
  _FakeAuth({this.available = true, this.result = true, this.throws = false});
  final bool available;
  final bool result;
  final bool throws;

  @override
  Future<bool> get canCheckBiometrics async => available;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    Iterable<AuthMessages> authMessages = const <AuthMessages>[],
    AuthenticationOptions options = const AuthenticationOptions(),
  }) async {
    if (throws) throw StateError('no hardware');
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DateTime now;
  late PasswordService vault;
  late PrivacyGateService gate;

  setUp(() async {
    now = DateTime(2026, 12, 14, 12);
    FlutterSecureStorage.setMockInitialValues({});
    vault = PasswordService(storage: FlutterSecureStorage());
    gate = PrivacyGateService(
      vault: vault,
      auth: _FakeAuth(),
      clock: () => now,
    )..start();
    await vault.setPin('1234');
    vault.lock();
  });

  tearDown(() => gate.dispose());

  test('locked by default; wrong PIN stays locked; correct PIN opens session', () async {
    expect(gate.isUnlocked, isFalse);
    expect(await gate.unlockWithPin('0000'), isFalse);
    expect(gate.isUnlocked, isFalse);
    expect(await gate.unlockWithPin('1234'), isTrue);
    expect(gate.isUnlocked, isTrue);
    expect(vault.isLocked, isFalse);
  });

  test('session expires after timeout and touch extends it', () async {
    expect(await gate.unlockWithPin('1234'), isTrue);
    now = now.add(const Duration(seconds: 50));
    gate.touch();
    now = now.add(const Duration(seconds: 50));
    expect(gate.isUnlocked, isTrue, reason: 'touch refreshed the window');
    now = now.add(const Duration(seconds: 11));
    expect(gate.isUnlocked, isFalse);
  });

  test('backgrounding locks immediately', () async {
    expect(await gate.unlockWithPin('1234'), isTrue);
    gate.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(gate.isUnlocked, isFalse);
  });

  test('vault lock cascades to the gate', () async {
    expect(await gate.unlockWithPin('1234'), isTrue);
    vault.lock();
    expect(gate.isUnlocked, isFalse);
  });

  test('biometric success opens gate session without unlocking vault', () async {
    expect(await gate.authenticateWithBiometric(), isTrue);
    expect(gate.isUnlocked, isTrue);
    expect(vault.isLocked, isTrue, reason: 'vault stays PIN-only');
  });

  test('biometric declined fails closed', () async {
    final declined = PrivacyGateService(
      vault: vault,
      auth: _FakeAuth(result: false),
      clock: () => now,
    );
    addTearDown(declined.dispose);
    expect(await declined.authenticateWithBiometric(), isFalse);
    expect(declined.isUnlocked, isFalse);
  });

  test('biometric unavailable/throwing fails closed', () async {
    final noBio = PrivacyGateService(
      vault: vault,
      auth: _FakeAuth(available: false),
      clock: () => now,
    );
    addTearDown(noBio.dispose);
    expect(await noBio.authenticateWithBiometric(), isFalse);
    expect(noBio.isUnlocked, isFalse);

    final throwing = PrivacyGateService(
      vault: vault,
      auth: _FakeAuth(throws: true),
      clock: () => now,
    );
    addTearDown(throwing.dispose);
    expect(await throwing.authenticateWithBiometric(), isFalse);
    expect(throwing.isUnlocked, isFalse);
  });

  test('no PIN configured: PIN unlock fails closed', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final freshVault = PasswordService(storage: FlutterSecureStorage());
    final freshGate = PrivacyGateService(
      vault: freshVault,
      auth: _FakeAuth(available: false),
      clock: () => now,
    );
    addTearDown(freshGate.dispose);
    expect(await freshGate.hasPin, isFalse);
    expect(await freshGate.unlockWithPin('1234'), isFalse);
    expect(freshGate.isUnlocked, isFalse);
  });
}
