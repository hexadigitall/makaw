import 'dart:math';

import 'password_service.dart';

/// Options for [PasswordGeneratorService.generate], mirroring Windows
/// `PasswordGeneratorService` defaults (`WD-PARITY-PWGEN`).
class PasswordGeneratorOptions {
  final int length;
  final bool upper;
  final bool lower;
  final bool digits;
  final bool symbols;
  final bool excludeAmbiguous;

  const PasswordGeneratorOptions({
    this.length = 20,
    this.upper = true,
    this.lower = true,
    this.digits = true,
    this.symbols = true,
    this.excludeAmbiguous = true,
  });
}

/// Cryptographically-random password generator + strength classifier,
/// behavior-compatible with the Windows implementation: ambiguous-free
/// pools, one guaranteed character per selected class, Fisher–Yates
/// shuffle, length clamped to 8–64.
class PasswordGeneratorService {
  PasswordGeneratorService({Random? random})
      : _random = random ?? Random.secure();

  final Random _random;

  static const String ambiguousChars = 'Il1O0o';
  static const String upperPool = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
  static const String upperAll = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  static const String lowerPool = 'abcdefghijkmnpqrstuvwxyz';
  static const String lowerAll = 'abcdefghijklmnopqrstuvwxyz';
  static const String digitPool = '23456789';
  static const String digitAll = '0123456789';
  static const String symbolPool = '!@#\$%^&*-_+=?';

  String generate([PasswordGeneratorOptions? options]) {
    final opt = options ?? const PasswordGeneratorOptions();
    final length = opt.length.clamp(8, 64);
    final pools = <String>[
      if (opt.upper) opt.excludeAmbiguous ? upperPool : upperAll,
      if (opt.lower) opt.excludeAmbiguous ? lowerPool : lowerAll,
      if (opt.digits) opt.excludeAmbiguous ? digitPool : digitAll,
      if (opt.symbols) symbolPool,
    ];
    if (pools.isEmpty) {
      pools.addAll([lowerPool, digitPool]);
    }
    var combined = pools.join();
    if (opt.excludeAmbiguous) {
      combined = combined
          .split('')
          .where((c) => !ambiguousChars.contains(c))
          .join();
    }
    final chars = <String>[];
    for (final pool in pools) {
      if (chars.length >= length) break;
      chars.add(pool[_random.nextInt(pool.length)]);
    }
    while (chars.length < length) {
      chars.add(combined[_random.nextInt(combined.length)]);
    }
    for (var i = chars.length - 1; i > 0; i--) {
      final j = _random.nextInt(i + 1);
      final tmp = chars[i];
      chars[i] = chars[j];
      chars[j] = tmp;
    }
    return chars.join();
  }

  /// Shannon-style estimate: length × log2(charset size), charset sized
  /// 26/26/10/24 per present class (symbols counted as 24).
  static double estimateEntropyBits(String password) {
    if (password.isEmpty) return 0;
    var charset = 0;
    var hasUpper = false;
    var hasLower = false;
    var hasDigit = false;
    var hasSymbol = false;
    for (final unit in password.codeUnits) {
      if (unit >= 65 && unit <= 90) {
        hasUpper = true;
      } else if (unit >= 97 && unit <= 122) {
        hasLower = true;
      } else if (unit >= 48 && unit <= 57) {
        hasDigit = true;
      } else {
        hasSymbol = true;
      }
    }
    if (hasUpper) charset += 26;
    if (hasLower) charset += 26;
    if (hasDigit) charset += 10;
    if (hasSymbol) charset += 24;
    if (charset <= 1) charset = 10;
    final bits = password.length * (log(charset) / log(2));
    return (bits * 10).round() / 10;
  }

  /// Strength classification mirroring Windows: Weak(1) <8 chars;
  /// Fair(2) <12 chars or <3 classes; Very Strong(4) ≥16 chars and ≥3
  /// classes; otherwise Strong(3).
  static ({String label, int score}) classifyStrength(String password) {
    if (password.isEmpty || password.length < 8) {
      return (label: 'Weak', score: 1);
    }
    var classes = 0;
    var hasUpper = false;
    var hasLower = false;
    var hasDigit = false;
    var hasSymbol = false;
    for (final unit in password.codeUnits) {
      if (unit >= 65 && unit <= 90) {
        hasUpper = true;
      } else if (unit >= 97 && unit <= 122) {
        hasLower = true;
      } else if (unit >= 48 && unit <= 57) {
        hasDigit = true;
      } else {
        hasSymbol = true;
      }
    }
    if (hasUpper) classes++;
    if (hasLower) classes++;
    if (hasDigit) classes++;
    if (hasSymbol) classes++;
    if (password.length < 12 || classes < 3) {
      return (label: 'Fair', score: 2);
    }
    if (password.length >= 16 && classes >= 3) {
      return (label: 'Very Strong', score: 4);
    }
    return (label: 'Strong', score: 3);
  }
}

/// Vault health report mirroring Windows `PasswordHealthAuditReport`:
/// score = 100 − 15·weak − 10·short − 12·reused − 8·httpOnly (clamped).
class PasswordHealthAudit {
  final int totalCount;
  final int healthScore;
  final int weakCount;
  final int shortCount;
  final int reusedCount;
  final int insecureHttpCount;
  final List<String> weakIds;
  final List<String> reusedIds;
  final String summary;

  const PasswordHealthAudit({
    required this.totalCount,
    required this.healthScore,
    required this.weakCount,
    required this.shortCount,
    required this.reusedCount,
    required this.insecureHttpCount,
    required this.weakIds,
    required this.reusedIds,
    required this.summary,
  });

  static PasswordHealthAudit auditEntries(List<PasswordEntry> entries) {
    if (entries.isEmpty) {
      return const PasswordHealthAudit(
        totalCount: 0,
        healthScore: 100,
        weakCount: 0,
        shortCount: 0,
        reusedCount: 0,
        insecureHttpCount: 0,
        weakIds: [],
        reusedIds: [],
        summary: 'No saved logins to audit. Vault health is 100/100.',
      );
    }
    final weakIds = <String>[];
    var shortCount = 0;
    var insecureHttp = 0;
    final groups = <String, List<String>>{};
    for (final e in entries) {
      final pwd = e.password;
      groups.putIfAbsent(pwd, () => []).add(e.id);
      if (pwd.length < 8) shortCount++;
      if (PasswordGeneratorService.classifyStrength(pwd).score < 3) {
        weakIds.add(e.id);
      }
      String scheme = '';
      try {
        scheme = Uri.parse(e.url).scheme.toLowerCase();
      } catch (_) {}
      if (scheme == 'http') insecureHttp++;
    }
    final reusedIds = <String>[
      for (final group in groups.values)
        if (group.length >= 2) ...group,
    ];
    var score =
        100 - (weakIds.length * 15) - (shortCount * 10) - (reusedIds.length * 12) - (insecureHttp * 8);
    score = score.clamp(0, 100).toInt();
    final summary =
        'Health Score $score/100 · ${entries.length} login(s): '
        '${weakIds.length} weak, $shortCount short (<8), '
        '${reusedIds.length} reused, $insecureHttp HTTP-only.';
    return PasswordHealthAudit(
      totalCount: entries.length,
      healthScore: score,
      weakCount: weakIds.length,
      shortCount: shortCount,
      reusedCount: reusedIds.length,
      insecureHttpCount: insecureHttp,
      weakIds: weakIds,
      reusedIds: reusedIds,
      summary: summary,
    );
  }
}
