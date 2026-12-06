import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/media/application/lan_peer_discovery.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/music/application/audio_tag_editor_service.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('MP3 — Non-Destructive ID3v2.3 Tag Editor & Universal Overrides', () {
    test('writes/overwrites Unicode ID3v2.3 tags cleanly with byte-for-byte audio preservation', () async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_id3_test_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final rawAudio = Uint8List.fromList(
        List<int>.generate(1024, (i) => (i % 2 == 0) ? 0xFF : (i * 17) & 0xFF),
      );
      final mp3File = File(p.join(tmpDir.path, 'track.mp3'))
        ..writeAsBytesSync(rawAudio);

      const tags1 = AudioTagMetadata(
        title: 'Zombié Live',
        artist: 'Fela Kuti',
        album: 'Shrine 1977',
        year: '1977',
        genre: 'Afrobeat',
      );
      final ok1 = await AudioTagEditorService.writeMp3Id3Tags(mp3File, tags1);
      expect(ok1, isTrue);

      final read1 = AudioTagEditorService.readMp3Id3Tags(mp3File);
      expect(read1, isNotNull);
      expect(read1!.title, 'Zombié Live');
      expect(read1.artist, 'Fela Kuti');
      expect(read1.album, 'Shrine 1977');
      expect(read1.year, '1977');
      expect(read1.genre, 'Afrobeat');

      // Audio bytes following the ID3 header must match original rawAudio exactly.
      var raf = mp3File.openSync(mode: FileMode.read);
      final off1 = AudioTagEditorService.computeId3v2Offset(raf, mp3File.lengthSync());
      raf.closeSync();
      expect(mp3File.readAsBytesSync().sublist(off1), orderedEquals(rawAudio));

      // Overwrite existing ID3 header cleanly.
      const tags2 = AudioTagMetadata(
        title: 'Water No Get Enemy',
        artist: 'Fela Anikulapo Kuti',
        album: 'Expensive Shit',
        year: '1975',
        genre: 'Afrobeat',
      );
      final ok2 = await AudioTagEditorService.writeMp3Id3Tags(mp3File, tags2);
      expect(ok2, isTrue);

      final read2 = AudioTagEditorService.readMp3Id3Tags(mp3File);
      expect(read2!.title, 'Water No Get Enemy');
      expect(read2.artist, 'Fela Anikulapo Kuti');
      expect(read2.album, 'Expensive Shit');
      raf = mp3File.openSync(mode: FileMode.read);
      final off2 = AudioTagEditorService.computeId3v2Offset(raf, mp3File.lengthSync());
      raf.closeSync();
      expect(mp3File.readAsBytesSync().sublist(off2), orderedEquals(rawAudio));
    });

    test('MusicPlayerService.updateSongTags rejects Private paths and persists across reloads', () async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_mp3_svc_tags_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final trackFile = File(p.join(tmpDir.path, 'lagos.mp3'))
        ..writeAsBytesSync([0xFF, 0xFB, 0x90, 0x64, 1, 2, 3, 4]);
      final privDir = Directory(p.join(tmpDir.path, '.makaw_private_downloads'))..createSync();
      final privFile = File(p.join(privDir.path, 'secret.mp3'))
        ..writeAsBytesSync([0xFF, 0xFB, 0x90, 0x64, 9, 8, 7, 6]);

      final song = SongInfo(
        id: 1,
        title: 'Old Title',
        artist: 'Old Artist',
        album: 'Old Album',
        filePath: trackFile.path,
        duration: 120000,
        size: trackFile.lengthSync(),
      );
      final privSong = SongInfo(
        id: 2,
        title: 'Secret',
        artist: 'Unknown',
        album: 'Private',
        filePath: privFile.path,
        duration: 60000,
        size: privFile.lengthSync(),
      );

      final svc1 = MusicPlayerService();
      addTearDown(svc1.dispose);
      svc1.setSongsForTest([song, privSong]);

      expect(
        await AudioTagEditorService.writeMp3Id3Tags(
          privFile,
          const AudioTagMetadata(title: 'Leaked', artist: 'X', album: 'Y'),
        ),
        isFalse,
      );
      expect(
        await svc1.updateSongTags(
          privSong,
          title: 'Leaked',
          artist: 'X',
          album: 'Y',
        ),
        isNull,
      );

      final updated = await svc1.updateSongTags(
        song,
        title: 'Eko Samba',
        artist: 'Lagos Collective',
        album: 'Island Groove',
        year: '2026',
        genre: 'Highlife',
      );
      expect(updated, isNotNull);
      expect(updated!.title, 'Eko Samba');
      expect(svc1.allSongs.first.artist, 'Lagos Collective');

      final svc2 = MusicPlayerService();
      addTearDown(svc2.dispose);
      await svc2.loadFavorites();
      expect(svc2.tagOverrideForSong(song.filePath)?.title, 'Eko Samba');
      expect(svc2.tagOverrideForSong(privFile.path), isNull);
    });
  });

  group('CN0 — Zero-Account LAN Peer Auto-Discovery Beacon', () {
    test('enforces protocol tag, rejects invalid payloads, and omits bearer tokens', () {
      final raw = LanPeerDiscoveryService.encodeAnnouncement(
        const LanPeerAnnouncement(
          deviceName: 'Studio Desktop',
          host: '192.168.1.44',
          port: 47791,
          announcedAtMs: 123456789,
        ),
      );
      final decodedMap = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
      expect(decodedMap.containsKey('token'), isFalse);
      expect(decodedMap['service'], LanPeerDiscoveryService.protocolTag);

      final parsed = LanPeerDiscoveryService.parseAnnouncement(raw);
      expect(parsed, isNotNull);
      expect(parsed!.deviceName, 'Studio Desktop');
      expect(parsed.pairingPrefix, 'makaw-pair://192.168.1.44:47791?token=');

      expect(
        LanPeerDiscoveryService.parseAnnouncement(
          utf8.encode(jsonEncode({'service': 'wrong', 'name': 'X', 'host': '1.2.3.4', 'port': 47791})),
        ),
        isNull,
      );
      expect(
        LanPeerDiscoveryService.parseAnnouncement(
          utf8.encode(jsonEncode({'service': LanPeerDiscoveryService.protocolTag, 'name': 'X', 'host': '1.2.3.4', 'port': 80})),
        ),
        isNull,
      );
    });

    test('discovers live UDP responder on loopback without exposing secrets', () async {
      final responder = await LanPeerDiscoveryService.startBeaconResponder(
        deviceName: 'Makaw Workstation',
        companionPort: 47791,
        advertiseHost: '127.0.0.1',
        beaconPort: 0,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      expect(responder, isNotNull);
      addTearDown(() => responder!.close());

      final found = await LanPeerDiscoveryService.discoverPeers(
        timeout: const Duration(milliseconds: 350),
        port: responder!.port,
        bindAddress: InternetAddress.loopbackIPv4,
        targetAddress: InternetAddress.loopbackIPv4,
      );

      expect(found, isNotEmpty);
      expect(found.first.deviceName, 'Makaw Workstation');
      expect(found.first.host, '127.0.0.1');
      expect(found.first.port, 47791);
    });
  });

  group('VD3 — Per-Series Subtitle Preference Memory', () {
    test('persists subtitle preference per series across sibling episodes and excludes movies/private', () async {
      final svc1 = VideoPlayerService();
      await svc1.loadResumePositions();

      const ep1 = '/storage/emulated/0/Movies/Silo.S02E01.mkv';
      const ep2 = '/storage/emulated/0/Movies/Silo.S02E02.mp4';
      const movie = '/storage/emulated/0/Movies/Dune (2021).mp4';
      const privEp = '/storage/emulated/0/.makaw_private_downloads/Silo.S02E03.mp4';

      expect(svc1.preferredSubtitlesForVideo(ep1), isNull);
      await svc1.setPreferredSubtitlesForVideo(ep1, false);
      expect(svc1.preferredSubtitlesForVideo(ep1), isFalse);
      expect(svc1.preferredSubtitlesForVideo(ep2), isFalse);

      await svc1.setPreferredSubtitlesForVideo(movie, false);
      await svc1.setPreferredSubtitlesForVideo(privEp, false);
      expect(svc1.preferredSubtitlesForVideo(movie), isNull);
      expect(svc1.preferredSubtitlesForVideo(privEp), isNull);

      final svc2 = VideoPlayerService();
      await svc2.loadResumePositions();
      expect(svc2.preferredSubtitlesForVideo(ep2), isFalse);

      await svc2.setPreferredSubtitlesForVideo(ep2, true);
      expect(svc2.preferredSubtitlesForVideo(ep1), isTrue);
    });
  });

  group('MP4 — Landscape Share-Sheet Scroll Safety', () {
    test('_showSharedUrlIntakeSheet configures scroll-controlled height-constrained sheet', () {
      final mainSource = File('lib/main.dart').readAsStringSync();
      final fnStart = mainSource.indexOf('Future<void> _showSharedUrlIntakeSheet');
      expect(fnStart, greaterThan(0));
      final slice = mainSource.substring(fnStart, fnStart + 1200);
      expect(slice, contains('isScrollControlled: true'));
      expect(slice, contains('SingleChildScrollView'));
      expect(slice, contains('ConstrainedBox'));
    });
  });
}
