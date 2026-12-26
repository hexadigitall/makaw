import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/application/download_naming_resolver.dart';

void main() {
  group('DownloadNamingResolver dotted filenames', () {
    test('suggested dotted name keeps every segment', () {
      final r = DownloadNamingResolver.resolve(
        url: 'https://thenkiri.com/download/Above.and.beyond.mkv',
        suggestedFilename: 'Above.and.beyond.mkv',
        linkText: 'Download Above and Beyond',
        pageTitle: 'Above and Beyond (2019) Movie Download',
        contentType: 'video/x-matroska',
      );
      expect(r.filename.toLowerCase(), contains('beyond'));
    });

    test('content-disposition dotted name keeps every segment', () {
      final r = DownloadNamingResolver.resolve(
        url: 'https://files.example.com/dl?id=42',
        contentDisposition: 'attachment; filename="Above.and.beyond.mkv"',
        pageTitle: 'nkiri movies',
        contentType: 'video/x-matroska',
      );
      expect(r.filename.toLowerCase(), contains('beyond'));
    });

    test('link text dotted name keeps every segment', () {
      final r = DownloadNamingResolver.resolve(
        url: 'https://thenkiri.com/movies/above-and-beyond-2019',
        linkText: 'Above.and.beyond.mkv',
        pageTitle: 'Download Above and Beyond 2019',
        contentType: 'video/x-matroska',
      );
      expect(r.filename.toLowerCase(), contains('beyond'));
    });

    test('full release dotted name keeps title segments', () {
      final r = DownloadNamingResolver.resolve(
        url:
            'https://cdn.example.com/a/b/Above.and.Beyond.2019.1080p.WEBRip.x264.mkv?token=zzz',
        suggestedFilename: 'Above.and.Beyond.2019.1080p.WEBRip.x264.mkv',
        contentType: 'video/x-matroska',
      );
      expect(r.filename.toLowerCase(), contains('beyond'));
    });
  });
}
