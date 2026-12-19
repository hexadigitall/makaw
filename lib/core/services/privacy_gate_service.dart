import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:local_auth/local_auth.dart';

import '../../features/browser/data/services/password_service.dart';

/// PV3 privacy gate: re-authentication (vault PIN, biometric fast-follow)
/// guarding private surfaces — Private downloads tab, Videos → Private
/// folder, and Incognito resumption.
///
/// Semantics (owner-directed, Dec 14):
/// - One credential source: the vault PIN. No PIN configured → gate cannot
///   open (callers direct the user to set one in Passwords); never
///   open-by-default.
/// - Successful auth grants a short session ([sessionTimeout], refreshed by
///   [touch] while a gated surface is in use).
/// - App backgrounding locks immediately; a vault lock cascades.
/// - Biometric success grants a gate session even while the vault stays
///   locked (vault contents remain PIN-only); PIN success unlocks both.
class PrivacyGateService extends ChangeNotifier with WidgetsBindingObserver {
  PrivacyGateService({
    PasswordService? vault,
    LocalAuthentication? auth,
    DateTime Function()? clock,
  })  : _vault = vault ?? passwordService,
        _auth = auth ?? LocalAuthentication(),
        _clock = clock ?? DateTime.now;

  final PasswordService _vault;
  final LocalAuthentication _auth;
  final DateTime Function() _clock;

  static const Duration sessionTimeout = Duration(seconds: 60);

  DateTime? _unlockedUntil;
  bool _started = false;

  bool get isUnlocked {
    final until = _unlockedUntil;
    return until != null && _clock().isBefore(until);
  }

  /// Registers lifecycle + vault-lock listeners. Idempotent.
  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _vault.addLockListener(_onVaultLock);
  }

  void _onVaultLock() {
    // Cascade only on an actual lock; session-open notifications (unlocked)
    // must not slam the gate shut.
    if (_vault.isLocked) lockNow();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      lockNow();
    }
  }

  /// Grants/refreshes the unlocked session after successful authentication.
  void markUnlocked() {
    _unlockedUntil = _clock().add(sessionTimeout);
    notifyListeners();
  }

  /// Extends an existing session while gated content is in active use.
  void touch() {
    if (isUnlocked) markUnlocked();
  }

  void lockNow() {
    if (_unlockedUntil == null) return;
    _unlockedUntil = null;
    notifyListeners();
  }

  Future<bool> get hasPin => _vault.hasPin();

  /// Biometric fast-follow. Returns false (never throws) when biometrics are
  /// unavailable, unenrolled, or cancelled — callers fall back to PIN.
  Future<bool> authenticateWithBiometric() async {
    try {
      if (!await _auth.canCheckBiometrics) return false;
      final ok = await _auth.authenticate(
        localizedReason: 'Unlock Vault',
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
      if (ok) markUnlocked();
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// Device-credential authentication for the *passwords* session only
  /// (biometric, falling back to the phone PIN/pattern/password). Unlike
  /// [authenticateWithBiometric] this deliberately does NOT grant the PV3
  /// privacy-gate session and does NOT unlock the vault; the caller opens
  /// the password session via `PasswordService.openSession()` on success.
  /// Returns false (never throws) when unavailable or cancelled.
  Future<bool> authenticateWithDevice({
    String reason = 'Unlock passwords',
  }) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );
    } catch (_) {
      return false;
    }
  }

  /// PIN authentication against the vault (also unlocks the vault).
  Future<bool> unlockWithPin(String pin) async {
    final ok = await _vault.unlockWithPin(pin);
    if (ok) markUnlocked();
    return ok;
  }

  @override
  void dispose() {
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      _vault.removeLockListener(_onVaultLock);
      _started = false;
    }
    super.dispose();
  }
}

/// App-wide gate instance (mirrors the `passwordService` singleton pattern).
final PrivacyGateService privacyGateService = PrivacyGateService();
