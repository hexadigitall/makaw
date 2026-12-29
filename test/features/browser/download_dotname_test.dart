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

    test('underscore-separated names render with spaces like dotted ones', () {
      final r = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.com/d/abc123',
        suggestedFilename: 'Above_and_beyond_2024_NKIRI.mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('UNDERSCORE RESOLVED: ${r.filename}');
      expect(r.filename, 'Above and beyond 2024.mkv');

      final c = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.com/d/abc123',
        suggestedFilename: 'Im_Glad_Id_Didnt_Say_It.mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('UNDERSCORE-CONTRACTION RESOLVED: ${c.filename}');
      expect(c.filename, contains("I'm Glad I'd Didn't Say It"));
    });

    test('hyphen-slug names render with spaces and strip the site', () {
      final r = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.com/d/abc123',
        suggestedFilename: 'Above-and-beyond-2024-NKIRI.mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('HYPHEN RESOLVED: ${r.filename}');
      expect(r.filename, 'Above and beyond 2024.mkv');

      final c = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.com/d/abc123',
        suggestedFilename: 'Im-Glad-Id-Didnt-Say-It.mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('HYPHEN-CONTRACTION RESOLVED: ${c.filename}');
      expect(c.filename, contains("I'm Glad I'd Didn't Say It"));
    });

    test('mid-name bracketed site + downloaded-from tail are stripped', () {
      final r = DownloadNamingResolver.resolve(
        url: 'https://thenkiri.net/d/abc123',
        suggestedFilename:
            'The.Legend.Of.Ochi.(NKIRI.COM).2025.WEBRip.DOWNLOADED.FROM.NKIRI.COM.mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('OCHI RESOLVED: ${r.filename}');
      expect(r.filename, 'The Legend Of Ochi 2025 WEBRip.mkv');
      expect(r.filename.toLowerCase(), isNot(contains('nkiri')));
      expect(r.filename.toLowerCase(), isNot(contains('downloaded')));
    });

    test('single intra-word hyphen titles are preserved', () {
      final r = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.com/d/abc123',
        suggestedFilename: 'Spider-Man.mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('SPIDER-MAN RESOLVED: ${r.filename}');
      expect(r.filename, 'Spider-Man.mkv');
    });

    test('leading site prefixes are stripped (XNXX_… style)', () {
      final r = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.com/d/abc123',
        suggestedFilename: 'XNXX_she_cant_wait_2024.mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('PREFIX RESOLVED: ${r.filename}');
      expect(r.filename, "she can't wait 2024.mkv");

      final d = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.com/d/abc123',
        suggestedFilename: 'xnxx.com - She Cant Wait (2024).mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('PREFIX-DOMAIN RESOLVED: ${d.filename}');
      expect(d.filename.toLowerCase(), contains('she can'));
      expect(d.filename.toLowerCase(), isNot(contains('xnxx')));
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
      // Appended site name ("nkiri com") is stripped; the title remains.
      expect(r.filename, 'How to Rob a Bank 2026.mkv');
    });

    test('appended site tags in brackets/dashes are stripped', () {
      for (final name in [
        'Above.and.beyond.2024 [NKIRI].mkv',
        'Above.and.beyond.2024 (nkiri.com).mkv',
        'Above.and.beyond.2024-NKIRI.mkv',
        'Above.and.beyond.2024 www.nkiri.com.mkv',
        'Above.and.beyond.2024.someblog.xyz.mkv',
      ]) {
        final r = DownloadNamingResolver.resolve(
          url: 'https://cdn.example.com/d/abc123',
          suggestedFilename: name,
          contentType: 'video/x-matroska',
          headBytes: ebmlHead,
        );
        // ignore: avoid_print
        print('SITE $name -> ${r.filename}');
        expect(r.filename.toLowerCase(), contains('above and beyond'));
        expect(r.filename.toLowerCase(), isNot(contains('nkiri')));
        expect(r.filename.toLowerCase(), isNot(contains('someblog')));
      }
    });

    test('contractions spelled without apostrophes are restored', () {
      final r = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.com/d/abc123',
        suggestedFilename: 'Im.Glad.Id.Didnt.Say.It.mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('CONTRACTION RESOLVED: ${r.filename}');
      expect(r.filename, contains("I'm Glad I'd Didn't Say It"));
    });

    test('ID abbreviation and noun Id are preserved', () {
      final id = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.com/d/abc123',
        suggestedFilename: 'The.ID.Files.2024.mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('ID RESOLVED: ${id.filename}');
      expect(id.filename, contains('ID'));
      expect(id.filename, isNot(contains("I'd")));

      final theId = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.com/d/abc123',
        suggestedFilename: 'The.Id.2024.mkv',
        contentType: 'video/x-matroska',
        headBytes: ebmlHead,
      );
      // ignore: avoid_print
      print('THE-ID RESOLVED: ${theId.filename}');
      expect(theId.filename, contains('The Id'));
    });
  });
}
