import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/utils/stable_path_id.dart';
import 'package:makaw/features/media/data/services/image_viewer_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Directory makeSongDir(List<String> names) {
    final dir = Directory.systemTemp.createTempSync('makaw_del_stale_');
    for (final name in names) {
      final bytes = List<int>.filled(2048, 7);
      if (name.toLowerCase().endsWith('.jpg')) {
        // Real JPEG magic so the image scan's signature filter keeps it.
        bytes[0] = 0xFF;
        bytes[1] = 0xD8;
        bytes[2] = 0xFF;
        bytes[3] = 0xE0;
      }
      File('${dir.path}${Platform.pathSeparator}$name').writeAsBytesSync(bytes);
    }
    return dir;
  }

  MusicPlayerService makeService() =>
      MusicPlayerService()..debugSkipAudioPlayerPlayback = true;

  test('shared stablePathId matches the music service identity function', () {
    expect(
      stablePathId('/music/alpha.mp3'),
      MusicPlayerService.stableIdForPath('/music/alpha.mp3'),
    );
    expect(stablePathId('/a/b.mp4'), isNot(stablePathId('/a/c.mp4')));
  });

  test('video scan uses stable ids and normalizes legacy favorite ids',
      () async {
    final dir = makeSongDir(['clip_a.mp4', 'clip_b.mp4']);
    addTearDown(() => dir.deleteSync(recursive: true));
    final pathA = '${dir.path}${Platform.pathSeparator}clip_a.mp4';
    SharedPreferences.setMockInitialValues({
      'video_favorites': jsonEncode([pathA.hashCode]),
    });

    final svc = VideoPlayerService();
    await svc.loadFavorites();
    await svc.scanAllVideos(force: true, scanRootsOverride: [dir.path]);

    final a = svc.allVideos.firstWhere((v) => v.filePath == pathA);
    expect(a.id, stablePathId(pathA));
    expect(svc.favoriteIds, [stablePathId(pathA)]);
    expect(svc.favorites.map((v) => v.filePath), [pathA]);
  });

  test('image scan uses stable ids and normalizes legacy favorite ids',
      () async {
    final dir = makeSongDir(['pic_a.jpg', 'pic_b.jpg']);
    addTearDown(() => dir.deleteSync(recursive: true));
    final pathA = '${dir.path}${Platform.pathSeparator}pic_a.jpg';
    SharedPreferences.setMockInitialValues({
      'image_favorites': jsonEncode([pathA.hashCode]),
    });

    final svc = ImageViewerService();
    await svc.loadFavorites();
    await svc.scanAllImages(force: true, scanRootsOverride: [dir.path]);

    final a = svc.allImages.firstWhere((i) => i.filePath == pathA);
    expect(a.id, stablePathId(pathA));
    expect(svc.favoriteIds, [stablePathId(pathA)]);
    expect(svc.favorites.map((i) => i.filePath), [pathA]);
  });

  test('stableIdForPath is deterministic and path-sensitive', () {
    final a = MusicPlayerService.stableIdForPath('/music/alpha.mp3');
    final b = MusicPlayerService.stableIdForPath('/music/alpha.mp3');
    final c = MusicPlayerService.stableIdForPath('/music/beta.mp3');
    expect(a, b);
    expect(a, isNot(c));
    expect(a, greaterThanOrEqualTo(0));
  });

  test('scan assigns stable ids that survive library changes', () async {
    final dir = makeSongDir(['alpha.mp3', 'beta.mp3']);
    addTearDown(() => dir.deleteSync(recursive: true));
    final svc = makeService();

    await svc.scanAllSongs(force: true, scanRootsOverride: [dir.path]);
    final first = {for (final s in svc.allSongs) s.filePath: s.id};
    expect(first.length, 2);
    for (final entry in first.entries) {
      expect(entry.value, MusicPlayerService.stableIdForPath(entry.key));
    }

    File('${dir.path}${Platform.pathSeparator}gamma.mp3')
        .writeAsBytesSync(List.filled(2048, 9));
    await svc.scanAllSongs(force: true, scanRootsOverride: [dir.path]);
    final second = {for (final s in svc.allSongs) s.filePath: s.id};
    expect(second.length, 3);
    for (final entry in first.entries) {
      expect(second[entry.key], entry.value,
          reason: 'id for ${entry.key} changed after adding a file');
    }
  });

  test('deleted song is pruned from queue, favorites and playlists on rescan',
      () async {
    final dir = makeSongDir(['alpha.mp3', 'beta.mp3']);
    addTearDown(() => dir.deleteSync(recursive: true));
    final svc = makeService();
    await svc.scanAllSongs(force: true, scanRootsOverride: [dir.path]);

    final alpha = svc.allSongs.firstWhere((s) => s.filePath.endsWith('alpha.mp3'));
    final beta = svc.allSongs.firstWhere((s) => s.filePath.endsWith('beta.mp3'));
    svc.toggleFavorite(alpha.id);
    svc.toggleFavorite(beta.id);
    svc.addToPlaylist('Mix', alpha.id);
    svc.addToPlaylist('Mix', beta.id);
    svc.addToQueue(alpha);
    svc.addToQueue(beta);
    expect(svc.queue.length, 2);
    expect(svc.favoriteIds, containsAll([alpha.id, beta.id]));

    // Simulate the delete flow: file removed, then forced rescan.
    File(beta.filePath).deleteSync();
    await svc.scanAllSongs(force: true, scanRootsOverride: [dir.path]);
    await Future<void>.delayed(Duration.zero);

    expect(svc.allSongs.map((s) => s.filePath), isNot(contains(beta.filePath)));
    expect(svc.queue.map((s) => s.filePath), [alpha.filePath]);
    expect(svc.favoriteIds, [alpha.id]);
    expect(svc.getPlaylistSongIds('Mix'), [alpha.id]);
    expect(svc.favorites.map((s) => s.filePath), [alpha.filePath]);
  });

  test('legacy positional favorite/playlist ids migrate via song cache',
      () async {
    final dir = makeSongDir(['alpha.mp3', 'beta.mp3']);
    addTearDown(() => dir.deleteSync(recursive: true));
    final alphaPath = '${dir.path}${Platform.pathSeparator}alpha.mp3';
    final betaPath = '${dir.path}${Platform.pathSeparator}beta.mp3';

    SharedPreferences.setMockInitialValues({
      'songList': jsonEncode([
        {'id': 1, 'title': 'alpha', 'artist': '', 'album': '', 'filePath': alphaPath, 'duration': 0, 'albumId': -1, 'size': 2048},
        {'id': 2, 'title': 'beta', 'artist': '', 'album': '', 'filePath': betaPath, 'duration': 0, 'albumId': -1, 'size': 2048},
      ]),
      'music_favorites': jsonEncode([2]),
      'music_playlists': jsonEncode([
        {'name': 'Legacy', 'songIds': [1, 2]},
      ]),
    });

    final svc = makeService();
    await svc.loadFavorites();
    await svc.loadPlaylists();

    expect(
      svc.favoriteIds,
      [MusicPlayerService.stableIdForPath(betaPath)],
    );
    expect(
      svc.getPlaylistSongIds('Legacy'),
      [
        MusicPlayerService.stableIdForPath(alphaPath),
        MusicPlayerService.stableIdForPath(betaPath),
      ],
    );
  });

  group('source invariants', () {
    String read(String path) =>
        File(path).readAsStringSync().replaceAll('\r\n', '\n');

    test('forced scans chain past an in-flight scan in all media services', () {
      for (final entry in {
        'lib/features/music/data/services/music_player_service.dart':
            'scanAllSongs(force: true',
        'lib/features/media/data/services/video_player_service.dart':
            'scanAllVideos(force: true',
        'lib/features/media/data/services/image_viewer_service.dart':
            'scanAllImages(force: true',
      }.entries) {
        final src = read(entry.key);
        expect(
          src,
          contains(
            '_activeScan!.then(\n        (_) => ${entry.value}',
          ),
          reason: '${entry.key} must chain a fresh forced scan',
        );
        expect(src, contains('_catalogGeneration'));
      }
    });

    test('video player delete refreshes the shared library before closing',
        () {
      final src = read('lib/features/media/presentation/pages/video_player_page.dart');
      final deleteStart = src.indexOf('void _deleteVideo()');
      expect(deleteStart, greaterThanOrEqualTo(0));
      final body = src.substring(deleteStart, deleteStart + 2200);
      expect(body, contains('scanAllVideos(force: true)'));
    });

    test('video player actions sheet exposes Delete video', () {
      final src = read('lib/features/media/presentation/pages/video_player_page.dart');
      final sheetStart = src.indexOf('void _showPlayerMoreSheet()');
      expect(sheetStart, greaterThanOrEqualTo(0));
      final body = src.substring(sheetStart, sheetStart + 7000);
      expect(body, contains('SingleChildScrollView'));
      expect(body, contains('isScrollControlled: true'));
      expect(body, contains("title: const Text('Delete video'"));
      expect(body, contains('_deleteVideo()'));
    });

    test('music select-bar delete button carries a tooltip', () {
      final src = read('lib/features/music/presentation/pages/music_player_page.dart');
      expect(src, contains("tooltip: 'Delete selected'"));
    });
  });
}
