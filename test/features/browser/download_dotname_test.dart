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

    test('truncated header name yields to fuller URL leaf', () {
      // Server/WebView hands back only the first dotted segment; the URL
      // leaf still carries the full period-separated release name.
      final r = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.com/files/Above.and.beyond.2024.mkv',
        contentDisposition: 'attachment; filename="Above.mkv"',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('TRUNCATED-CD RESOLVED: ${r.filename} | title: ${r.displayTitle}');
      expect(r.filename.toLowerCase(), contains('beyond'));
      expect(r.filename, isNot('Above.mkv'));
    });

    test('truncated suggested name yields to fuller final leaf', () {
      final r = DownloadNamingResolver.resolve(
        url: 'https://thenkiri.com/download?id=7',
        finalUrl: 'https://cdn.example.com/Anyone.but.you.2023.mkv',
        suggestedFilename: 'Anyone.mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('TRUNCATED-SUGGESTED RESOLVED: ${r.filename}');
      expect(r.filename.toLowerCase(), contains('but you'));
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
