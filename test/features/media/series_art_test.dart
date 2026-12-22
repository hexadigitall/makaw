import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/media/data/services/media_thumbnail_service.dart';
import 'package:makaw/features/media/data/services/series_art_service.dart';

String _p(Directory dir, String name) =>
    '${dir.path}${Platform.pathSeparator}$name';

void _touchFile(File f) {
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(const [1, 2, 3]);
}

void main() {
  group('SeriesArtResolver.findSidecarPoster', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('makaw_seriesart_');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('finds poster in the series root from a season-folder episode', () {
      final season = Directory(_p(root, 'Season 1'))..createSync();
      final ep = File(_p(season, 'ep01.mkv'));
      _touchFile(ep);
      _touchFile(File(_p(root, 'poster.jpg')));

      final hit = SeriesArtResolver.findSidecarPoster(
        coverFilePath: ep.path,
        seriesTitle: 'Cupertino',
      );
      expect(hit, _p(root, 'poster.jpg'));
    });

    test('cover directory wins over the series root', () {
      final season = Directory(_p(root, 'Season 1'))..createSync();
      final ep = File(_p(season, 'ep01.mkv'));
      _touchFile(ep);
      _touchFile(File(_p(season, 'folder.png')));
      _touchFile(File(_p(root, 'poster.jpg')));

      final hit = SeriesArtResolver.findSidecarPoster(
        coverFilePath: ep.path,
        seriesTitle: 'Cupertino',
      );
      expect(hit, _p(season, 'folder.png'));
    });

    test('finds fanart and series-named art in the episode folder', () {
      final dir = Directory(_p(root, 'Cupertino'))..createSync();
      final ep = File(_p(dir, 'ep.mkv'));
      _touchFile(ep);

      _touchFile(File(_p(dir, 'fanart.jpg')));
      expect(
        SeriesArtResolver.findSidecarPoster(
          coverFilePath: ep.path,
          seriesTitle: 'Cupertino',
        ),
        _p(dir, 'fanart.jpg'),
      );

      File(_p(dir, 'fanart.jpg')).deleteSync();
      _touchFile(File(_p(dir, 'Cupertino.WEBP')));
      expect(
        SeriesArtResolver.findSidecarPoster(
          coverFilePath: ep.path,
          seriesTitle: 'Cupertino',
        ),
        _p(dir, 'Cupertino.WEBP'),
      );
    });

    test('returns null when no sidecar art exists', () {
      final dir = Directory(_p(root, 'Nothing'))..createSync();
      final ep = File(_p(dir, 'ep.mkv'));
      _touchFile(ep);
      expect(
        SeriesArtResolver.findSidecarPoster(
          coverFilePath: ep.path,
          seriesTitle: 'Nothing',
        ),
        isNull,
      );
    });
  });

  group('SeriesArtResolver monogram helpers', () {
    test('initials from first two alphanumeric words', () {
      expect(SeriesArtResolver.initialsFor('Cupertino'), 'C');
      expect(SeriesArtResolver.initialsFor('The Daily Show'), 'TD');
      expect(SeriesArtResolver.initialsFor('  spaced   out  '), 'SO');
      expect(SeriesArtResolver.initialsFor(''), '?');
      expect(SeriesArtResolver.initialsFor('99 Luftballons'), '9L');
    });

    test('palette index is stable and in range', () {
      final a = SeriesArtResolver.paletteIndexFor('Cupertino');
      final b = SeriesArtResolver.paletteIndexFor('cupertino');
      expect(a, b);
      expect(a, inInclusiveRange(0, 7));
    });
  });

  group('MediaThumbnailService graceful failure', () {
    test('missing video file resolves null instead of throwing', () async {
      MediaThumbnailService.instance.clearCache();
      final bytes = await MediaThumbnailService.instance
          .getThumbnail('/no/such/video.mkv', isVideo: true);
      expect(bytes, isNull);
    });
  });
}
