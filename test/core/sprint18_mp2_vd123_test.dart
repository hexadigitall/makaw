import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const mediaChannel = MethodChannel('com.hexadigitall.makaw/media');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mediaChannel, null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mediaChannel, null);
  });

  group('MP2 — Native Android PiP & Play as Audio Handoff', () {
    test('AndroidManifest configures MainActivity PiP while keeping ExternalFileActivity isolated', () {
      final manifest = XmlDocument.parse(
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      );
      final activities = manifest.findAllElements('activity').toList();

      final mainAct = activities.firstWhere(
        (a) => a.getAttribute('android:name') == '.MainActivity',
      );
      expect(mainAct.getAttribute('android:supportsPictureInPicture'), 'true');

      final extAct = activities.firstWhere(
        (a) => a.getAttribute('android:name') == '.ExternalFileActivity',
      );
      expect(extAct.getAttribute('android:excludeFromRecents'), 'true');
      expect(extAct.getAttribute('android:supportsPictureInPicture'), isNull);

      final controlsKt = File(
        'android/app/src/main/kotlin/com/hexadigitall/makaw/VideoControls.kt',
      ).readAsStringSync();
      expect(controlsKt, contains('"enterPiP"'));
      expect(controlsKt, contains('"isPiPSupported"'));
      expect(controlsKt, contains('coerceIn(0.42, 2.38)'));
    });

    test('playVideoAsAudio hands off video track, timestamp, and foreground notification', () async {
      final mediaCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mediaChannel, (call) async {
        mediaCalls.add(call);
        return true;
      });

      final musicSvc = MusicPlayerService()..debugSkipAudioPlayerPlayback = true;
      addTearDown(musicSvc.dispose);

      final ok = await musicSvc.playVideoAsAudio(
        filePath: '/storage/Movies/Inception.2010.mkv',
        title: 'Inception (2010)',
        startPosition: const Duration(minutes: 42, seconds: 15),
        duration: const Duration(hours: 2, minutes: 28),
      );

      expect(ok, isTrue);
      expect(musicSvc.isPlaying, isTrue);
      expect(musicSvc.currentSong?.title, 'Inception (2010)');
      expect(musicSvc.currentSong?.album, 'Play as Audio');
      expect(musicSvc.position, const Duration(minutes: 42, seconds: 15));

      final fgCalls =
          mediaCalls.where((c) => c.method == 'startForeground').toList();
      expect(fgCalls, isNotEmpty);
      expect(fgCalls.last.arguments['title'], 'Inception (2010)');
      expect(
        fgCalls.last.arguments['position'],
        const Duration(minutes: 42, seconds: 15).inMilliseconds,
      );
    });
  });

  group('VD3 & MP2 — Video Player Wiring Regression Guard', () {
    test('video_player_page exposes PiP, Play as Audio, Next Episode countdown & omits Discover/Watchlist', () {
      final src = File(
        p.join('lib', 'features', 'media', 'presentation', 'pages', 'video_player_page.dart'),
      ).readAsStringSync();

      expect(src, contains('_enterPictureInPicture'));
      expect(src, contains('_playCurrentAsAudio'));
      expect(src, contains('Play as Audio (Background)'));
      expect(src, contains('_startNextEpisodeCountdown'));
      expect(src, contains('Up Next in'));
      expect(src, isNot(contains('_openWatchlistSheet')));
      expect(src, isNot(contains('VideoDiscoverView')));
    });
  });
}
