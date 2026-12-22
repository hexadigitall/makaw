import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/media/application/video_library_organizer.dart';

String read(String path) => File(path).readAsStringSync();

void main() {
  group('folder poster picker', () {
    test('prefers poster over folder/cover/backdrop, case-insensitive', () {
      expect(
        VideoLibraryOrganizer.pickFolderPosterFile([
          'backdrop.jpg',
          'cover.png',
          'Folder.JPEG',
          'POSTER.webp',
          'episode.mkv',
        ]),
        'POSTER.webp',
      );
      expect(
        VideoLibraryOrganizer.pickFolderPosterFile([
          'backdrop.jpg',
          'cover.png',
          'folder.jpg',
        ]),
        'folder.jpg',
      );
      expect(
        VideoLibraryOrganizer.pickFolderPosterFile(['COVER.JPG']),
        'COVER.JPG',
      );
    });

    test('returns null when no sidecar art exists', () {
      expect(
        VideoLibraryOrganizer.pickFolderPosterFile([
          'Cupertino.S01E01.mkv',
          'notes.txt',
          'poster.txt',
          'my-poster.jpg',
        ]),
        isNull,
      );
      expect(VideoLibraryOrganizer.pickFolderPosterFile(const []), isNull);
    });
  });

  group('now-playing identity regression', () {
    final src = read(
      'lib/features/media/presentation/pages/video_player_page.dart',
    );

    test('active identity publishes at controller creation, not after init',
        () {
      final publishIdx = src.indexOf('_publishActiveVideoIdentity(isPlaying: false)');
      final initIdx = src.indexOf('controller.initialize()');
      expect(publishIdx, greaterThanOrEqualTo(0));
      expect(initIdx, greaterThan(0));
      expect(publishIdx, lessThan(initIdx));
      expect(src, contains('void _publishActiveVideoIdentity'));
      expect(src, contains('_publishActiveVideoIdentity(isPlaying: true)'));
    });

    test('player title resolves the cleaned library title', () {
      expect(src, contains('_cleanTitleForPath'));
      expect(src, contains('VideoTitleParser.parse('));
      expect(src, contains('.displayTitle'));
    });

    test('series folders lead with art, private folders keep the lock badge',
        () {
      expect(src, contains('_buildFolderLeading'));
      expect(src, contains('_posterFileForFolder'));
      // Sidecar search delegated to SeriesArtResolver (series root +
      // season folders); picker itself still lives in the organizer.
      expect(src, contains('SeriesArtResolver.findSidecarPoster'));
      expect(src, contains('_SeriesMonogramArt'));
      expect(src, contains('VideoFolderKind.privateFolder'));
      expect(src, contains('Icons.tv_rounded'));
    });
  });
}
