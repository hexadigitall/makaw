import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/utils/stable_path_id.dart';
import 'package:makaw/features/media/application/video_library_organizer.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VideoPlayerService.renameVideoFile', () {
    late Directory tempDir;
    late Directory moviesDir;
    late File originalFile;
    late VideoPlayerService service;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = Directory.systemTemp.createTempSync('makaw_video_rename_');
      moviesDir = Directory(p.join(tempDir.path, 'Movies'))..createSync();
      originalFile = File(p.join(moviesDir.path, 'Raw.Clip.2026.mp4'))
        ..writeAsBytesSync(List<int>.filled(4096, 7));

      service = VideoPlayerService();
      await service.scanAllVideos(
        force: true,
        scanRootsOverride: [tempDir.path],
      );
    });

    tearDown(() {
      service.dispose();
      try {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('renames file in place, preserves extension, and migrates metadata',
        () async {
      final oldPath = originalFile.path;
      final oldId = stablePathId(oldPath);

      service.toggleFavorite(oldId);
      service.saveResume(oldPath, 42000, 120000);
      await service.setVideoCategoryOverride(oldPath, VideoCategory.series);
      await service.setVideoSeriesOverride(oldPath, 'My Series');
      service.createPlaylist('Watchlist');
      service.addToPlaylist('Watchlist', oldId);

      final res = await service.renameVideoFile(oldPath, 'Cleaned Cut');
      expect(res.success, isTrue);
      expect(res.destinationPath, isNotNull);

      final newPath = res.destinationPath!;
      final newId = stablePathId(newPath);
      expect(p.dirname(newPath), moviesDir.path);
      expect(p.basename(newPath), 'Cleaned Cut.mp4');
      expect(File(oldPath).existsSync(), isFalse);
      expect(File(newPath).existsSync(), isTrue);

      expect(service.allVideos.any((v) => v.filePath == oldPath), isFalse);
      final updated = service.allVideos.where((v) => v.filePath == newPath).first;
      expect(updated.id, newId);
      expect(updated.fileName, 'Cleaned Cut.mp4');

      expect(service.isFavorite(oldId), isFalse);
      expect(service.isFavorite(newId), isTrue);
      expect(service.resumePosition(oldPath), 0);
      expect(service.resumePosition(newPath), 42000);
      expect(service.categoryOverrides[oldPath], isNull);
      expect(service.categoryOverrides[newPath], VideoCategory.series);
      expect(service.seriesOverrides[oldPath], isNull);
      expect(service.seriesOverrides[newPath], 'My Series');

      final plVideos = service.getPlaylistVideos('Watchlist');
      expect(plVideos.map((v) => v.filePath).toList(), [newPath]);
    });

    test('rejects empty or invalid punctuation-only names', () async {
      final oldPath = originalFile.path;
      final res = await service.renameVideoFile(oldPath, '   /:*?"<>|...  ');
      expect(res.success, isFalse);
      expect(res.error, isNotNull);
      expect(File(oldPath).existsSync(), isTrue);
      expect(service.allVideos.any((v) => v.filePath == oldPath), isTrue);
    });
  });
}
