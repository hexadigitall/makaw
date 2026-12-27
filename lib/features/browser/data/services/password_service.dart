import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../application/password_fill_policy.dart';
import 'password_generator_service.dart';

class PasswordVaultLockedException implements Exception {
  const PasswordVaultLockedException([
    this.message = 'Password vault is locked.',
  ]);

  final String message;

  @override
  String toString() => 'PasswordVaultLockedException: $message';
}

class PasswordEntry {
  final String id;
  final String url;
  final String domain;
  final String username;
  final String password;
  final DateTime createdAt;
  final DateTime updatedAt;

  PasswordEntry({
    required this.id,
    required this.url,
    required this.domain,
    required this.username,
    required this.password,
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'url': url,
    'domain': domain,
    'username': username,
    'password': password,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory PasswordEntry.fromJson(Map<String, dynamic> json) => PasswordEntry(
    id: json['id'] as String,
    url: json['url'] as String,
    domain: json['domain'] as String,
    username: json['username'] as String,
    password: json['password'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String),
    updatedAt: DateTime.parse(json['updatedAt'] as String),
  );
}

class PasswordService {
  PasswordService({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  final List<PasswordEntry> _cache = [];
  final List<void Function()> _lockListeners = [];
  final Random _random = Random.secure();

  bool _loaded = false;
  bool _unlocked = false;
  int _idSeq = 0;
  Future<void> _serial = Future<void>.value();
  DateTime? _pickerLeaseUntil;

  static const keyPrefix = 'makaw_pass_';
  static const neverSavePrefix = 'makaw_never_save_';
  static const pinStorageKey = 'makaw_master_pin';

  bool get isUnlocked => _unlocked;
  bool get isLocked => !_unlocked;

  /// Credentials already loaded in memory while the vault is unlocked. Used
  /// for local UI affordances such as omnibox saved-login completion; never
  /// exposes passwords and returns empty while locked or before first load.
  List<PasswordEntry> get unlockedEntries =>
      _unlocked && _loaded ? List.unmodifiable(_cache) : const [];
  bool get hasActiveExternalPickerLease =>
      _pickerLeaseUntil != null && DateTime.now().isBefore(_pickerLeaseUntil!);

  void addLockListener(void Function() listener) {
    if (!_lockListeners.contains(listener)) {
      _lockListeners.add(listener);
    }
  }

  void removeLockListener(void Function() listener) {
    _lockListeners.remove(listener);
  }

  void _notifyLockListeners() {
    for (final listener in List<void Function()>.of(_lockListeners)) {
      listener();
    }
  }

  void lock() {
    _pickerLeaseUntil = null;
    final hadState = _unlocked || _loaded || _cache.isNotEmpty;
    _unlocked = false;
    _loaded = false;
    _cache.clear();
    if (hadState) {
      _notifyLockListeners();
    }
  }

  /// Locks when the app moves to background UNLESS the user is inside an
  /// active external file picker / share sheet opened from an unlocked vault.
  void lockOnBackground() {
    if (hasActiveExternalPickerLease) return;
    lock();
  }

  /// Keeps an already-unlocked vault unlocked across an external OS picker /
  /// share sheet transition (`AppLifecycleState.paused`), clearing on return.
  Future<T> runWithExternalPickerLease<T>(
    Future<T> Function() action, {
    Duration maxDuration = const Duration(minutes: 3),
  }) async {
    if (_unlocked) {
      _pickerLeaseUntil = DateTime.now().add(maxDuration);
    }
    try {
      return await action();
    } finally {
      _pickerLeaseUntil = null;
    }
  }

  /// Stored PIN format `v2:<saltHex>:<sha256hex(salt + pin)>`. Values without
  /// the prefix are legacy plaintext PINs written by earlier builds; they
  /// still verify and are migrated to the hashed form on first success.
  static const _pinHashPrefix = 'v2:';

  Future<String?> _readStoredPin() => _storage.read(key: pinStorageKey);

  Future<void> _writePin(String pin) async {
    final salt = List<int>.generate(16, (_) => _random.nextInt(256));
    final saltHex =
        salt.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final digest = sha256.convert(_pinDigestInput(salt, pin.trim()));
    await _storage.write(
      key: pinStorageKey,
      value: '$_pinHashPrefix$saltHex:${digest.toString()}',
    );
  }

  static List<int> _pinDigestInput(List<int> salt, String pin) =>
      [...salt, ...utf8.encode(pin)];

  bool _pinMatches(String stored, String pin) {
    final cleaned = pin.trim();
    if (stored.startsWith(_pinHashPrefix)) {
      final parts = stored.split(':');
      if (parts.length != 3) return false;
      final saltHex = parts[1];
      if (saltHex.length.isOdd) return false;
      final salt = <int>[];
      for (var i = 0; i < saltHex.length; i += 2) {
        final byte = int.tryParse(saltHex.substring(i, i + 2), radix: 16);
        if (byte == null) return false;
        salt.add(byte);
      }
      final expected = sha256.convert(_pinDigestInput(salt, cleaned)).toString();
      return _constantTimeEquals(expected, parts[2]);
    }
    // Legacy plaintext PIN written by earlier builds.
    return _constantTimeEquals(cleaned, stored);
  }

  Future<bool> changePin(String currentPin, String newPin) {
    final cleanedNew = newPin.trim();
    if (cleanedNew.length < 4) {
      throw ArgumentError('PIN must be at least 4 characters.');
    }
    return _enqueue(() async {
      final stored = await _readStoredPin();
      if (stored == null || stored.isEmpty) return false;
      if (!_pinMatches(stored, currentPin)) return false;
      await _writePin(cleanedNew);
      _unlocked = true;
      if (!_loaded) await _loadAll();
      _notifyLockListeners();
      return true;
    });
  }

  /// Removes the optional app PIN after verifying [currentPin]. The session
  /// stays open; afterwards passwords unlock with the device lock alone.
  Future<bool> removePin(String currentPin) {
    return _enqueue(() async {
      final stored = await _readStoredPin();
      if (stored == null || stored.isEmpty) return false;
      if (!_pinMatches(stored, currentPin)) return false;
      await _storage.delete(key: pinStorageKey);
      _unlocked = true;
      if (!_loaded) await _loadAll();
      _notifyLockListeners();
      return true;
    });
  }

  Future<bool> hasPin() async {
    final pin = await _readStoredPin();
    return pin != null && pin.isNotEmpty;
  }

  Future<void> setPin(String pin) {
    return _enqueue(() async {
      final cleaned = pin.trim();
      if (cleaned.length < 4) {
        throw ArgumentError('PIN must be at least 4 characters.');
      }
      final existing = await _readStoredPin();
      if (existing != null && existing.isNotEmpty) {
        throw StateError('An app PIN is already set.');
      }
      await _writePin(cleaned);
      _unlocked = true;
      if (!_loaded) await _loadAll();
      _notifyLockListeners();
    });
  }

  Future<bool> unlockWithPin(String pin) {
    return _enqueue(() async {
      final stored = await _readStoredPin();
      if (stored == null || stored.isEmpty) {
        _unlocked = false;
        return false;
      }
      if (!_pinMatches(stored, pin)) {
        return false;
      }
      // Transparent migration of legacy plaintext PINs to the hashed form.
      if (!stored.startsWith(_pinHashPrefix)) {
        await _writePin(pin);
      }
      _unlocked = true;
      if (!_loaded) await _loadAll();
      _notifyLockListeners();
      return true;
    });
  }

  /// Opens an in-memory session without a PIN check. Callers must have
  /// authenticated first (biometric/device credential) or confirmed that no
  /// PIN is configured. Entries stay encrypted at rest in secure storage;
  /// this only flips the session flag, like Chrome after device unlock.
  Future<void> openSession() {
    return _enqueue(() async {
      _unlocked = true;
      if (!_loaded) await _loadAll();
      _notifyLockListeners();
    });
  }

  Future<List<PasswordEntry>> getAll() async {
    _requireUnlocked();
    return _enqueue(() async {
      _requireUnlocked();
      if (!_loaded) await _loadAll();
      return List.unmodifiable(_cache);
    });
  }

  Future<List<PasswordEntry>> getForUrl(String url) async {
    _requireUnlocked();
    return _enqueue(() async {
      _requireUnlocked();
      if (!_loaded) await _loadAll();
      final domain = _extractDomain(url);
      return _cache.where((e) => e.domain == domain || e.url == url).toList();
    });
  }

  /// Returns credentials for [pageUrl]'s verified HTTPS site. Exact-host
  /// matches come first, followed by same-registrable-domain matches (the
  /// picker labels the saved host so the user can see the relationship).
  ///
  /// Chrome-shaped session rule: with no app PIN configured the session
  /// opens silently (entries are Keystore-encrypted at rest and the device
  /// lock guards the phone). With a PIN configured and the session locked,
  /// this throws [PasswordVaultLockedException] until the caller
  /// authenticates (biometric/device credential or PIN) and opens a session.
  Future<List<PasswordEntry>> getForVerifiedHttpsOrigin(String pageUrl) async {
    if (!PasswordFillPolicy.isEligibleHttpsOrigin(pageUrl)) {
      return const [];
    }
    return _enqueue(() async {
      if (!_unlocked) {
        final stored = await _readStoredPin();
        if (stored != null && stored.isNotEmpty) {
          throw const PasswordVaultLockedException();
        }
        _unlocked = true;
        if (!_loaded) await _loadAll();
        _notifyLockListeners();
      }
      if (!_loaded) await _loadAll();
      final matched = _cache
          .where((e) => PasswordFillPolicy.matchesVerifiedOrigin(
                entryUrl: e.url,
                entryDomain: e.domain,
                pageUrl: pageUrl,
              ))
          .toList();
      matched.sort((a, b) {
        final aExact = PasswordFillPolicy.matchesExactOrigin(
          entryUrl: a.url,
          entryDomain: a.domain,
          pageUrl: pageUrl,
        );
        final bExact = PasswordFillPolicy.matchesExactOrigin(
          entryUrl: b.url,
          entryDomain: b.domain,
          pageUrl: pageUrl,
        );
        if (aExact != bExact) return aExact ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
      return matched;
    });
  }

  Future<bool> isNeverSaveOrigin(String pageUrl) async {
    final host = PasswordFillPolicy.canonicalOriginHost(pageUrl);
    if (host == null) return false;
    final val = await _storage.read(key: '$neverSavePrefix$host');
    return val == '1';
  }

  Future<void> addNeverSaveOrigin(String pageUrl) async {
    final host = PasswordFillPolicy.canonicalOriginHost(pageUrl);
    if (host == null) return;
    await _storage.write(key: '$neverSavePrefix$host', value: '1');
  }

  Future<void> removeNeverSaveOrigin(String pageUrl) async {
    final host = PasswordFillPolicy.canonicalOriginHost(pageUrl);
    if (host == null) return;
    await _storage.delete(key: '$neverSavePrefix$host');
  }

  Future<PasswordEntry> save(
    String url,
    String username,
    String password,
  ) async {
    _requireUnlocked();
    return _enqueue(() async {
      _requireUnlocked();
      if (!_loaded) await _loadAll();
      final now = DateTime.now();
      final domain = _extractDomain(url);
      final existingIndex = _cache.indexWhere(
        (e) => e.domain == domain && e.username == username,
      );
      final PasswordEntry entry;
      if (existingIndex >= 0) {
        final existing = _cache[existingIndex];
        entry = PasswordEntry(
          id: existing.id,
          url: url,
          domain: domain,
          username: username,
          password: password,
          createdAt: existing.createdAt,
          updatedAt: now,
        );
      } else {
        entry = PasswordEntry(
          id: _generateId(now),
          url: url,
          domain: domain,
          username: username,
          password: password,
          createdAt: now,
          updatedAt: now,
        );
      }
      await _writeRecord(entry);
      if (existingIndex >= 0) {
        _cache[existingIndex] = entry;
      } else {
        _cache.add(entry);
      }
      return entry;
    });
  }

  Future<PasswordEntry> update(
    String id, {
    required String url,
    required String username,
    required String password,
  }) async {
    _requireUnlocked();
    return _enqueue(() async {
      _requireUnlocked();
      if (!_loaded) await _loadAll();
      final index = _cache.indexWhere((e) => e.id == id);
      if (index < 0) {
        throw StateError('Password entry not found: $id');
      }
      final existing = _cache[index];
      final now = DateTime.now();
      final updated = PasswordEntry(
        id: existing.id,
        url: url,
        domain: _extractDomain(url),
        username: username,
        password: password,
        createdAt: existing.createdAt,
        updatedAt: now,
      );
      await _writeRecord(updated);
      _cache[index] = updated;
      return updated;
    });
  }

  Future<PasswordEntry> importPassword(
    String domain,
    String url,
    String username,
    String password,
  ) async {
    _requireUnlocked();
    return _enqueue(() async {
      _requireUnlocked();
      if (!_loaded) await _loadAll();
      final now = DateTime.now();
      final entry = PasswordEntry(
        id: _generateId(now),
        url: url,
        domain: domain,
        username: username,
        password: password,
        createdAt: now,
        updatedAt: now,
      );
      await _writeRecord(entry);
      _cache.add(entry);
      return entry;
    });
  }

  /// True when [username] is a hostname/URL mistakenly stored as a
  /// username (the Windows 3.15.0 CSV-import corruption: Chrome's `name`
  /// column — the site hostname — landed in Username). Real usernames are
  /// emails or handles, never the site's own host or an `http(s)://` URL.
  static bool isCorruptUsername(
    String username, {
    String? url,
    String? domain,
  }) {
    final u = username.trim().toLowerCase();
    if (u.isEmpty) return false;
    if (u.startsWith('http://') || u.startsWith('https://')) return true;
    final urlHost = url == null
        ? null
        : PasswordFillPolicy.normalizeStoredHost(url);
    if (urlHost != null && u == urlHost) return true;
    final dom = domain == null
        ? null
        : PasswordFillPolicy.normalizeStoredHost(domain);
    if (dom != null && u == dom) return true;
    if (url != null && u == url.trim().toLowerCase()) return true;
    return false;
  }

  /// Imports a parsed batch inside a single serialized queue step with
  /// duplicate detection (case-insensitive domain + username) and per-row
  /// fault tolerance so one write failure never aborts valid neighbors.
  Future<({int imported, int updated, int skipped, List<String> errors})>
  importBatch(
    List<({String url, String domain, String username, String password})> rows, {
    bool updateExisting = false,
  }) async {
    _requireUnlocked();
    return _enqueue(() async {
      _requireUnlocked();
      if (!_loaded) await _loadAll();
      var imported = 0;
      var updated = 0;
      var skipped = 0;
      final errors = <String>[];

      for (final row in rows) {
        final domKey = row.domain.trim().toLowerCase();
        final userKey = row.username.trim().toLowerCase();
        // Vault cleanup (Windows 3.15.0 incident): a clean incoming row
        // replaces/deletes any corrupt sibling on the same domain whose
        // "username" is the hostname/URL itself, so autofill can never
        // submit the hostname as the username again.
        if (!isCorruptUsername(row.username, url: row.url, domain: row.domain)) {
          final corruptSiblings = _cache
              .where(
                (e) =>
                    e.domain.trim().toLowerCase() == domKey &&
                    isCorruptUsername(e.username, url: e.url, domain: e.domain),
              )
              .toList();
          for (final bad in corruptSiblings) {
            await _storage.delete(key: '$keyPrefix${bad.id}');
            _cache.remove(bad);
          }
        }
        final idx = _cache.indexWhere(
          (e) =>
              e.domain.trim().toLowerCase() == domKey &&
              e.username.trim().toLowerCase() == userKey,
        );
        try {
          if (idx >= 0) {
            final existing = _cache[idx];
            if (updateExisting && existing.password != row.password) {
              final next = PasswordEntry(
                id: existing.id,
                url: row.url.isNotEmpty ? row.url : existing.url,
                domain: existing.domain,
                username: existing.username,
                password: row.password,
                createdAt: existing.createdAt,
                updatedAt: DateTime.now(),
              );
              await _writeRecord(next);
              _cache[idx] = next;
              updated++;
            } else {
              skipped++;
            }
          } else {
            final now = DateTime.now();
            final entry = PasswordEntry(
              id: _generateId(now),
              url: row.url,
              domain: row.domain,
              username: row.username,
              password: row.password,
              createdAt: now,
              updatedAt: now,
            );
            await _writeRecord(entry);
            _cache.add(entry);
            imported++;
          }
        } catch (e) {
          errors.add('Error importing password for ${row.domain}: $e');
        }
      }
      return (
        imported: imported,
        updated: updated,
        skipped: skipped,
        errors: errors,
      );
    });
  }

  /// Generates a cryptographically random strong password containing upper,
  /// lower, numeric, and (when enabled) symbol characters. Delegates to
  /// [PasswordGeneratorService] (Windows `WD-PARITY-PWGEN` spec).
  static String generateStrongPassword({
    int length = 16,
    bool includeSymbols = true,
  }) {
    return PasswordGeneratorService().generate(
      PasswordGeneratorOptions(length: length, symbols: includeSymbols),
    );
  }

  /// Flags short (`< 8` chars) and domain-reused credentials cleanly in memory.
  static ({
    int weakCount,
    int reusedCount,
    Set<String> weakIds,
    Set<String> reusedIds,
  }) analyzeHealth(List<PasswordEntry> entries) {
    final weakIds = <String>{};
    final bySecret = <String, List<PasswordEntry>>{};
    for (final e in entries) {
      if (e.password.length < 8) {
        weakIds.add(e.id);
      }
      if (e.password.isNotEmpty) {
        bySecret.putIfAbsent(e.password, () => []).add(e);
      }
    }
    final reusedIds = <String>{};
    for (final group in bySecret.values) {
      final domains = group.map((e) => e.domain.toLowerCase()).toSet();
      if (domains.length > 1) {
        for (final e in group) {
          reusedIds.add(e.id);
        }
      }
    }
    return (
      weakCount: weakIds.length,
      reusedCount: reusedIds.length,
      weakIds: weakIds,
      reusedIds: reusedIds,
    );
  }

  Future<void> delete(String id) async {
    _requireUnlocked();
    return _enqueue(() async {
      _requireUnlocked();
      if (!_loaded) await _loadAll();
      await _storage.delete(key: '$keyPrefix$id');
      _cache.removeWhere((e) => e.id == id);
    });
  }

  void _requireUnlocked() {
    if (!_unlocked) {
      throw const PasswordVaultLockedException();
    }
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serial = _serial.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<void> _loadAll() async {
    final allKeys = await _storage.readAll();
    final loaded = <PasswordEntry>[];
    for (final entry in allKeys.entries) {
      if (entry.key.startsWith(keyPrefix)) {
        try {
          final json = jsonDecode(entry.value) as Map<String, dynamic>;
          loaded.add(PasswordEntry.fromJson(json));
        } catch (_) {
          // Leave unreadable records untouched rather than deleting them.
        }
      }
    }
    _cache
      ..clear()
      ..addAll(loaded);
    _loaded = true;
  }

  Future<void> _writeRecord(PasswordEntry entry) async {
    await _storage.write(
      key: '$keyPrefix${entry.id}',
      value: jsonEncode(entry.toJson()),
    );
  }

  String _generateId(DateTime now) {
    String candidate;
    do {
      _idSeq++;
      final bytes = List<int>.generate(6, (_) => _random.nextInt(256));
      final suffix = bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      candidate = '${now.microsecondsSinceEpoch}_${_idSeq}_$suffix';
    } while (_cache.any((e) => e.id == candidate));
    return candidate;
  }

  bool _constantTimeEquals(String a, String b) {
    final aUnits = a.codeUnits;
    final bUnits = b.codeUnits;
    final maxLen = aUnits.length > bUnits.length ? aUnits.length : bUnits.length;
    var diff = aUnits.length ^ bUnits.length;
    for (var i = 0; i < maxLen; i++) {
      final ac = i < aUnits.length ? aUnits[i] : 0;
      final bc = i < bUnits.length ? bUnits[i] : 0;
      diff |= ac ^ bc;
    }
    return diff == 0;
  }

  String _extractDomain(String url) {
    try {
      final uri = Uri.parse(url);
      return uri.host.isNotEmpty ? uri.host.replaceFirst('www.', '') : url;
    } catch (_) {
      return url;
    }
  }
}

final passwordService = PasswordService();
