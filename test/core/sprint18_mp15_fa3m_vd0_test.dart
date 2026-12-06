import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/documents/data/services/file_action_service.dart';
import 'package:makaw/features/documents/data/services/makaw_trash_service.dart';
import 'package:makaw/features/media/application/video_series_continuity.dart';
import 'package:makaw/features/media/domain/entities/video_file_info.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/presentation/pages/music_player_page.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const audioFxChannel = MethodChannel('com.hexadigitall.makaw/audio_fx');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audioFxChannel, null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audioFxChannel, null);
  });

  group('MP1 — Native LoudnessEnhancer & EQ Presets', () {
    test('exposes Afrobeats and Cinema presets with 5 bands each', () {
      expect(MusicPlayerService.eqPresets.containsKey('Afrobeats'), isTrue);
      expect(MusicPlayerService.eqPresets.containsKey('Cinema'), isTrue);
      expect(MusicPlayerService.eqPresets['Afrobeats'], hasLength(5));
      expect(MusicPlayerService.eqPresets['Cinema'], hasLength(5));
    });

    test('setLoudnessGain clamps range, enables DSP, invokes native channel, and persists', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(audioFxChannel, (call) async {
        calls.add(call);
        return true;
      });

      final svc = MusicPlayerService()..debugForceAndroidAudioFx = true;
      addTearDown(svc.dispose);

      await svc.setLoudnessGain(0.75);
      expect(svc.eqEnabled, isTrue);
      expect(svc.loudnessGain, closeTo(0.75, 0.0001));

      final loudnessCall =
          calls.where((c) => c.method == 'setLoudnessGain').toList();
      expect(loudnessCall, isNotEmpty);
      expect(loudnessCall.last.arguments, {'gainMb': 750});

      await svc.setLoudnessGain(1.8);
      expect(svc.loudnessGain, 1.0);
      await svc.setLoudnessGain(-0.4);
      expect(svc.loudnessGain, 0.0);

      await svc.setLoudnessGain(0.6);
      final reloaded = MusicPlayerService();
      addTearDown(reloaded.dispose);
      await reloaded.init();
      expect(reloaded.loudnessGain, closeTo(0.6, 0.0001));
    });
  });

  group('MP5 — Play History Persistence & Live Smart Mixes', () {
    test('recordPlay tracks non-private plays, persists, and builds live Smart Mixes', () async {
      final svc = MusicPlayerService();
      addTearDown(svc.dispose);

      final s1 = SongInfo(
        id: 1,
        title: 'Essence',
        artist: 'Wizkid',
        album: 'Made in Lagos',
        filePath: '/storage/Music/essence.mp3',
        duration: 248000,
        size: 6200000,
      );
      final s2 = SongInfo(
        id: 2,
        title: 'Last Last',
        artist: 'Burna Boy',
        album: 'Love Damini',
        filePath: '/storage/Music/last_last.mp3',
        duration: 172000,
        size: 4800000,
      );
      final s3 = SongInfo(
        id: 3,
        title: 'Calm Down',
        artist: 'Rema',
        album: 'Rave & Roses',
        filePath: '/storage/Music/calm_down.mp3',
        duration: 219000,
        size: 5400000,
      );
      final privateSong = SongInfo(
        id: 4,
        title: 'Voice Note',
        artist: 'Private',
        album: 'Vault',
        filePath: '/storage/Private/secret_note.mp3',
        duration: 90000,
        size: 1200000,
      );

      svc.setSongsForTest([s1, s2, s3, privateSong]);
      svc.toggleFavorite(s1.id);

      final staleNow = DateTime.now().millisecondsSinceEpoch -
          (20 * 24 * 60 * 60 * 1000);
      svc.recordPlay(s1, playedAtMs: staleNow);
      svc.recordPlay(s2);
      svc.recordPlay(s2);
      svc.recordPlay(privateSong);

      // Private path must never be recorded in play history.
      expect(svc.playCounts.containsKey(privateSong.filePath), isFalse);
      expect(svc.playCounts[s2.filePath], 2);
      expect(svc.playCounts[s1.filePath], 1);

      final mixes = svc.smartMixes;
      final byKind = {for (final m in mixes) m.kind: m};
      expect(byKind[SmartMixKind.mostPlayed]?.tracks.first.filePath, s2.filePath);
      expect(byKind[SmartMixKind.neverPlayed]?.tracks.map((t) => t.filePath), [s3.filePath]);
      expect(byKind[SmartMixKind.forgottenFavorites]?.tracks.map((t) => t.filePath), [s1.filePath]);

      // Give unawaited _savePlayHistory microtask a tick to flush before reload.
      await Future<void>.delayed(Duration.zero);

      final reloaded = MusicPlayerService();
      addTearDown(reloaded.dispose);
      await reloaded.init();
      reloaded.setSongsForTest([s1, s2, s3]);
      expect(reloaded.playCounts[s2.filePath], 2);
      expect(reloaded.smartMixes.first.kind, SmartMixKind.mostPlayed);
    });
  });

  group('FA3 & MP5 — Music Action Parity & Playlists Smart Mixes UI', () {
    test('music_player_page removes share stub and wires real Share/Copy/Move/Trash', () {
      final src = File(
        p.join('lib', 'features', 'music', 'presentation', 'pages', 'music_player_page.dart'),
      ).readAsStringSync();
      expect(src, isNot(contains('Share coming soon')));
      expect(src, contains('Share.shareXFiles'));
      expect(src, contains('FileActionService.copyItems'));
      expect(src, contains('FileActionService.moveItems'));
      expect(src, contains('FileActionService.deleteItems'));
    });

    testWidgets('MusicPlayerWidget renders Smart Mixes inside Playlists tab', (tester) async {
      final svc = MusicPlayerService();
      addTearDown(svc.dispose);

      final t1 = SongInfo(
        id: 11,
        title: 'Soweto Blues',
        artist: 'Artist A',
        album: 'Album A',
        filePath: '/tmp/music/soweto.mp3',
        duration: 195000,
        size: 4200000,
      );
      final t2 = SongInfo(
        id: 12,
        title: 'Lagos Midnight',
        artist: 'Artist B',
        album: 'Album B',
        filePath: '/tmp/music/lagos.mp3',
        duration: 210000,
        size: 4600000,
      );
      svc.setSongsForTest([t1, t2]);
      svc.recordPlay(t1);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            musicPlayerServiceProvider.overrideWith((ref) => svc),
          ],
          child: MaterialApp(
            theme: MakawTheme.materialDarkTheme,
            home: const Scaffold(body: MusicPlayerWidget()),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Playlists'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Smart Mixes'), findsOneWidget);
      expect(find.text('Most Played'), findsOneWidget);
      expect(find.text('Recently Added'), findsOneWidget);
      expect(find.text('Unplayed Discovery'), findsOneWidget);
    });
  });

  group('VD0 — 1-Tap Watched Series Cleanup to Recoverable Trash', () {
    test('moves only watched series episodes to Trash and leaves unwatched intact', () async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_vd0_cleanup_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final ep1File = File(p.join(tmpDir.path, 'Series.S01E01.mkv'))
        ..writeAsBytesSync(List<int>.filled(64, 1));
      final ep2File = File(p.join(tmpDir.path, 'Series.S01E02.mkv'))
        ..writeAsBytesSync(List<int>.filled(64, 2));
      final ep3File = File(p.join(tmpDir.path, 'Series.S01E03.mkv'))
        ..writeAsBytesSync(List<int>.filled(64, 3));

      final trashDir = Directory(p.join(tmpDir.path, '.makaw_trash'));
      final trash = MakawTrashService(trashRootOverride: trashDir.path);

      final videos = [
        VideoFileInfo(
          id: 1,
          filePath: ep1File.path,
          fileName: p.basename(ep1File.path),
          folder: 'Series',
          fileSize: 64,
        ),
        VideoFileInfo(
          id: 2,
          filePath: ep2File.path,
          fileName: p.basename(ep2File.path),
          folder: 'Series',
          fileSize: 64,
        ),
        VideoFileInfo(
          id: 3,
          filePath: ep3File.path,
          fileName: p.basename(ep3File.path),
          folder: 'Series',
          fileSize: 64,
        ),
      ];

      final completed = {ep1File.path, ep2File.path};
      final summary = VideoSeriesContinuityEngine.summarizeSeries(
        videos,
        isCompleted: completed.contains,
        hasResume: (_) => false,
      );

      expect(summary, isNotNull);
      expect(summary!.watchedCount, 2);
      expect(summary.watchedFiles.map((v) => v.filePath).toList(), [
        ep1File.path,
        ep2File.path,
      ]);

      final res = await FileActionService.deleteItems(
        summary.watchedFiles.map((v) => v.filePath).toList(),
        permanent: false,
        originWorkspace: 'videos',
        trashService: trash,
      );

      expect(res.succeeded, 2);
      expect(ep1File.existsSync(), isFalse);
      expect(ep2File.existsSync(), isFalse);
      expect(ep3File.existsSync(), isTrue);

      final trashed = await trash.listTrash();
      expect(trashed, hasLength(2));

      final restored = await trash.restoreFromTrash([trashed.first.id]);
      expect(restored.succeeded, 1);
      expect(File(trashed.first.originalPath).existsSync(), isTrue);
    });
  });
}
