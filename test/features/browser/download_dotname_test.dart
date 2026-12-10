import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/application/download_naming_resolver.dart';

void main() {
  group('period-separated download names (thenkiri/downloadwella style)', () {
    final ebmlHead = Uint8List.fromList([0x1A, 0x45, 0xDF, 0xA3, 0, 0, 0, 0]);

    test('URL leaf with dots and .mkv.html suffix resolves full spaced name', () {
      final r = DownloadNamingResolver.resolve(
        url:
            'https://downloadwella.com/7qu3gs80ya1f/How.to.Rob.a.Bank.2026.1080p.WEBRip.mkv.html',
        suggestedFilename: 'How.to.Rob.a.Bank.2026.1080p.WEBRip.mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
        pageTitle: 'How to Rob a Bank (2026) Download Hollywood Movie - Nkiri',
      );
      // ignore: avoid_print
      print('RESOLVED: ${r.filename} | title: ${r.displayTitle}');
      expect(r.filename, isNot('How.mkv'));
      expect(r.filename, contains('How to Rob a Bank'));
      expect(r.filename.toLowerCase(), endsWith('.mkv'));
      expect(r.filename, isNot(contains('..')));
    });

    test('Content-Disposition dotted name renders full with spaces', () {
      final r = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.com/d/abc123',
        contentDisposition:
            'attachment; filename="How.to.Rob.a.Bank.2026.nkiri.com.mkv"',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('CD RESOLVED: ${r.filename} | title: ${r.displayTitle}');
      expect(r.filename, 'How to Rob a Bank 2026 nkiri com.mkv');
    });
  });
}
