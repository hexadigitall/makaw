import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/data/services/password_generator_service.dart';
import 'package:makaw/features/browser/data/services/password_service.dart';

PasswordEntry _entry(String id, String url, String password) => PasswordEntry(
      id: id,
      url: url,
      domain: Uri.parse(url).host,
      username: 'user$id',
      password: password,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

void main() {
  group('PasswordGeneratorService.generate', () {
    test('defaults: 20 chars, all classes, no ambiguous characters', () {
      final gen = PasswordGeneratorService(random: Random(42));
      final pwd = gen.generate();
      expect(pwd.length, 20);
      expect(RegExp(r'[A-Z]').hasMatch(pwd), isTrue);
      expect(RegExp(r'[a-z]').hasMatch(pwd), isTrue);
      expect(RegExp(r'[0-9]').hasMatch(pwd), isTrue);
      expect(RegExp(r'[!@#$%^&*\-_=+?]').hasMatch(pwd), isTrue);
      expect(pwd.contains(RegExp(r'[Il1O0o]')), isFalse);
    });

    test('is deterministic for a seeded random', () {
      final a = PasswordGeneratorService(random: Random(7)).generate();
      final b = PasswordGeneratorService(random: Random(7)).generate();
      expect(a, b);
    });

    test('clamps length and honours class toggles', () {
      final gen = PasswordGeneratorService(random: Random(3));
      expect(gen.generate(const PasswordGeneratorOptions(length: 4)).length, 8);
      expect(
          gen.generate(const PasswordGeneratorOptions(length: 100)).length,
          64);
      final digitsOnly = gen.generate(const PasswordGeneratorOptions(
        length: 12,
        upper: false,
        lower: false,
        symbols: false,
      ));
      expect(RegExp(r'^[0-9]+$').hasMatch(digitsOnly), isTrue);
      final noSymbols = gen.generate(
          const PasswordGeneratorOptions(length: 16, symbols: false));
      expect(RegExp(r'[!@#$%^&*\-_=+?]').hasMatch(noSymbols), isFalse);
    });

    test('empty pools fall back to lower+digits (Windows behaviour)', () {
      final gen = PasswordGeneratorService(random: Random(11));
      final pwd = gen.generate(const PasswordGeneratorOptions(
        length: 16,
        upper: false,
        lower: false,
        digits: false,
        symbols: false,
      ));
      expect(pwd.length, 16);
      expect(RegExp(r'^[a-z0-9]+$').hasMatch(pwd), isTrue);
    });
  });

  group('PasswordGeneratorService.classifyStrength / entropy', () {
    test('mirrors the Windows bands', () {
      expect(PasswordGeneratorService.classifyStrength('short'),
          (label: 'Weak', score: 1));
      expect(PasswordGeneratorService.classifyStrength('abcdefghij'),
          (label: 'Fair', score: 2));
      expect(PasswordGeneratorService.classifyStrength('Abcdefghij1!'),
          (label: 'Strong', score: 3));
      expect(PasswordGeneratorService.classifyStrength('Abcdefghij1!klmno'),
          (label: 'Very Strong', score: 4));
      // 16 chars but only 2 classes: Fair wins over length (spec order).
      expect(PasswordGeneratorService.classifyStrength('abcdefghijklmnop'),
          (label: 'Fair', score: 2));
    });

    test('entropy scales with length and charset', () {
      expect(PasswordGeneratorService.estimateEntropyBits(''), 0);
      final lowerOnly =
          PasswordGeneratorService.estimateEntropyBits('abcdefgh');
      final mixed =
          PasswordGeneratorService.estimateEntropyBits('Abcdefghij1!klmno');
      expect(lowerOnly, closeTo(37.6, 0.2)); // 8 * log2(26)
      expect(mixed, greaterThan(lowerOnly * 2));
    });
  });

  group('PasswordHealthAudit', () {
    test('scores weak/short/reused/http with the Windows formula', () {
      final audit = PasswordHealthAudit.auditEntries([
        _entry('1', 'http://alpha.example', 'abc'),
        _entry('2', 'https://beta.example', 'abc'),
        _entry('3', 'https://gamma.example', 'UniqueVeryStrong!99x'),
        _entry('4', 'http://delta.example', 'Another!Strong99zz'),
      ]);
      expect(audit.totalCount, 4);
      expect(audit.weakCount, 2);
      expect(audit.shortCount, 2);
      expect(audit.reusedCount, 2);
      expect(audit.insecureHttpCount, 2);
      // 100 - 2*15 (weak) - 2*10 (short) - 2*12 (reused) - 2*8 (http) = 10
      expect(audit.healthScore, 10);
      expect(audit.summary, contains('Health Score 10/100'));
      expect(audit.weakIds, containsAll(['1', '2']));
      expect(audit.reusedIds, containsAll(['1', '2']));
    });

    test('empty vault audits at 100/100', () {
      final audit = PasswordHealthAudit.auditEntries(const []);
      expect(audit.healthScore, 100);
      expect(audit.summary, contains('No saved logins to audit'));
    });
  });
}
