import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/domain/entities/song_info.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.hexadigitall.makaw/media');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MusicPlayerService.shared = null;
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  List<MethodCall> callsNamed(String method) =>
      calls.where((c) => c.method == method).toList();

  SongInfo song(String path) => SongInfo(
        id: MusicPlayerService.stableIdForPath(path),
        title: path,
        artist: 'QA',
        album: '',
        filePath: path,
        duration: 60000,
        albumId: -1,
        size: 2048,
      );

  test('music pause()/play() sync the post-action state to the session',
      () async {
    final svc = MusicPlayerService()..debugSkipAudioPlayerPlayback = true;
    final s = song('/music/alpha.mp3');
    svc.setSongsForTest([s]);
    svc.addToQueue(s);
    svc.currentIndex = 0;
    // Let just_audio's initial (paused) playerState event settle so it
    // cannot interleave with the explicit play()/pause() assertions.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    calls.clear();

    await svc.pause();
    expect(svc.isPlaying, isFalse);
    final pauseSync = callsNamed('updatePlaybackState').last;
    expect((pauseSync.arguments as Map)['isPlaying'], isFalse);

    calls.clear();
    await svc.play();
    expect(svc.isPlaying, isTrue);
    final playSync = callsNamed('updatePlaybackState').last;
    expect((playSync.arguments as Map)['isPlaying'], isTrue);
    // Full notification refresh carries the same committed state.
    final shown = callsNamed('startForeground');
    if (shown.isNotEmpty) {
      expect((shown.last.arguments as Map)['isPlaying'], isTrue);
    }
  });

  test('video active lifecycle drives the system media notification',
      () async {
    final svc = VideoPlayerService();
    svc.setActiveVideo(
      path: '/movies/clip_a.mp4',
      title: 'clip_a.mp4',
      isPlaying: true,
      positionMs: 12000,
      durationMs: 120000,
    );

    final shown = callsNamed('startForeground');
    expect(shown, hasLength(1));
    final args = shown.single.arguments as Map;
    expect(args['title'], 'clip_a.mp4');
    expect(args['album'], '');
    expect(args['isPlaying'], isTrue);
    expect(args['position'], 12000);
    expect(args['duration'], 120000);

    calls.clear();
    svc.updateActiveProgress(isPlaying: false, positionMs: 20000);
    final syncs = callsNamed('updatePlaybackState');
    expect(syncs, hasLength(1));
    expect((syncs.single.arguments as Map)['isPlaying'], isFalse);
    expect((syncs.single.arguments as Map)['position'], 20000);
    expect(svc.isVideoPlaying, isFalse);

    calls.clear();
    svc.stopActiveVideo();
    expect(callsNamed('stopForeground'), hasLength(1));
  });

  group('source invariants', () {
    String read(String path) =>
        File(path).readAsStringSync().replaceAll('\r\n', '\n');

    test('paused PlaybackState uses speed 0.0 (no position drift)', () {
      final kt = read(
        'android/app/src/main/kotlin/com/hexadigitall/makaw/MediaSessionService.kt',
      );
      expect(kt, contains('if (isPlaying) 1.0f else 0.0f'));
      expect(kt, contains('lastIsPlaying != isPlaying'));
      expect(kt, contains('artworkExecutor'));
      expect(kt, contains('VISIBILITY_PRIVATE'));
      expect(kt, contains('FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK'));
      expect(kt, contains('EXTRA_ALBUM'));
      expect(kt, contains('launcherArtwork'));
      expect(kt, contains('METADATA_KEY_ALBUM_ART'));
      expect(kt, contains('svc.updateSession('));
    });

    test('notification channel payload carries album for the media session',
        () {
      final main = read('lib/main.dart');
      expect(main, contains('album: song.displayAlbum,'));
      final service = read('lib/core/services/media_notification_service.dart');
      expect(service, contains("'album': album ?? '',"));
      final activity = read(
        'android/app/src/main/kotlin/com/hexadigitall/makaw/MainActivity.kt',
      );
      expect(
        activity,
        contains('putExtra(MediaSessionService.EXTRA_ALBUM, album)'),
      );
    });

    test('player loading scaffold and session title follow current track',
        () {
      final src = read(
        'lib/features/media/presentation/pages/video_player_page.dart',
      );
      expect(src, contains('_currentTitle().isNotEmpty'));
      expect(src, contains('title: _currentTitle(),'));
      expect(src, isNot(contains('title: widget.title,')));
    });
  });
}
