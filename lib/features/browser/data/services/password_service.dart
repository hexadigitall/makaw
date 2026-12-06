import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../application/password_fill_policy.dart';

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

  static const keyPrefix = 'makaw_pass_';
  static const neverSavePrefix = 'makaw_never_save_';
  static const pinStorageKey = 'makaw_master_pin';

  bool get isUnlocked => _unlocked;
  bool get isLocked => !_unlocked;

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
    final hadState = _unlocked || _loaded || _cache.isNotEmpty;
    _unlocked = false;
    _loaded = false;
    _cache.clear();
    if (hadState) {
      _notifyLockListeners();
    }
  }

  Future<bool> hasPin() async {
    final pin = await _storage.read(key: pinStorageKey);
    return pin != null && pin.isNotEmpty;
  }

  Future<void> setPin(String pin) {
    return _enqueue(() async {
      final cleaned = pin.trim();
      if (cleaned.length < 4) {
        throw ArgumentError('PIN must be at least 4 characters.');
      }
      final existing = await _storage.read(key: pinStorageKey);
      if (existing != null && existing.isNotEmpty) {
        throw StateError('A master PIN is already set.');
      }
      await _storage.write(key: pinStorageKey, value: cleaned);
      _unlocked = true;
      _notifyLockListeners();
    });
  }

  Future<bool> unlockWithPin(String pin) {
    return _enqueue(() async {
      final stored = await _storage.read(key: pinStorageKey);
      if (stored == null || stored.isEmpty) {
        _unlocked = false;
        return false;
      }
      if (!_constantTimeEquals(pin.trim(), stored)) {
        return false;
      }
      _unlocked = true;
      _notifyLockListeners();
      return true;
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

  /// Returns only credentials strictly bound to [pageUrl]'s verified HTTPS origin.
  Future<List<PasswordEntry>> getForVerifiedHttpsOrigin(String pageUrl) async {
    _requireUnlocked();
    if (!PasswordFillPolicy.isEligibleHttpsOrigin(pageUrl)) {
      return const [];
    }
    return _enqueue(() async {
      _requireUnlocked();
      if (!_loaded) await _loadAll();
      return _cache
          .where((e) => PasswordFillPolicy.matchesVerifiedOrigin(
                entryUrl: e.url,
                entryDomain: e.domain,
                pageUrl: pageUrl,
              ))
          .toList();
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
