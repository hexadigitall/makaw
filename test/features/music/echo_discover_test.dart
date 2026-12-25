import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:makaw/features/documents/domain/document_creation_policy.dart';
import 'package:makaw/features/music/application/audio_tag_editor_service.dart';
import 'package:makaw/features/music/data/services/echo_discover/echo_catalog.dart';
import 'package:makaw/features/music/data/services/echo_discover/echo_discover_service.dart';
import 'package:makaw/features/music/data/services/echo_discover/echo_library_resolver.dart';
import 'package:makaw/features/music/data/services/echo_discover/echo_playlist_download_manager.dart';
import 'package:makaw/features/music/data/services/echo_discover/echo_providers.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/presentation/pages/echo_discover_view.dart';
import 'package:makaw/features/music/presentation/pages/echo_downloads_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

SongInfo _localSong(int id, String title, String artist) => SongInfo(
  id: id,
  title: title,
  artist: artist,
  album: 'Local Album',
  filePath: '/music/local$id.mp3',
  duration: 180000,
);

EchoCatalogTrack _track(
  String id, {
  EchoAvailability availability = EchoAvailability.freeMp3Download,
  String? downloadUrl = 'https://example.com/a.mp3',
  String? previewUrl,
  String? coverArtUrl,
}) => EchoCatalogTrack(
  id: id,
  title: 'Song $id',
  artist: 'Artist $id',
  sourceName: 'Test',
  coverArtUrl: coverArtUrl,
  downloadUrl: downloadUrl,
  previewUrl: previewUrl,
  sourceFormat: 'mp3',
  availability: availability,
);

class _FakeProvider implements EchoCatalogProvider {
  _FakeProvider(this.playlists);
  final List<EchoCuratedPlaylist> playlists;
  int calls = 0;

  @override
  String get sourceName => 'Fake';

  @override
  Future<List<EchoCuratedPlaylist>> fetchPlaylists({
    required String region,
    required http.Client client,
  }) async {
    calls++;
    return playlists;
  }
}

EchoCuratedPlaylist _playlist(String id, List<EchoCatalogTrack> tracks) =>
    EchoCuratedPlaylist(
      id: id,
      title: 'Chart $id',
      region: 'Global',
      sourceName: 'Test',
      supportsFullMp3: true,
      tracks: tracks,
    );

/// Enqueue completes without file IO so widget tests can exercise the
/// sheet → sub-mode switch flow under fake async.
class _InstantManager extends EchoPlaylistDownloadManager {
  _InstantManager()
    : super(
        journalDirOverride: Directory.systemTemp,
        targetRootOverride: Directory.systemTemp,
      );

  @override
  Future<EchoPlaylistJob> enqueuePlaylist(EchoCuratedPlaylist playlist) async {
    final List<EchoTrackJob> tracks = [];
    for (final t in playlist.tracks) {
      final jt = EchoTrackJob(trackId: t.id, title: t.title, artist: t.artist);
      jt.status = EchoTrackJobStatus.skippedExisting;
      jt.bytesDone = 1;
      jt.bytesTotal = 1;
      jt.finalPath = p.join(Directory.systemTemp.path, '${t.id}.mp3');
      tracks.add(jt);
    }
    return EchoPlaylistJob(
      id: 'instant-${playlist.id}',
      title: playlist.title,
      folderPath: Directory.systemTemp.path,
      createdAtMs: 0,
      tracks: tracks,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('provider parsers', () {
    test('Deezer chart parses tracks with previews', () {
      final pl = DeezerChartCatalogProvider.parseChart({
        'tracks': {
          'data': [
            {
              'id': 1,
              'title': 'Song One',
              'duration': 200,
              'preview': 'https://cdn.example/p.mp3',
              'artist': {'name': 'Artist A'},
              'album': {'title': 'Alb', 'cover_medium': 'https://img/c.jpg'},
            },
          ],
        },
      });
      expect(pl, isNotNull);
      final t = pl!.tracks.single;
      expect(t.title, 'Song One');
      expect(t.previewUrl, contains('p.mp3'));
      expect(t.availability, EchoAvailability.preview30sOnly);
      expect(t.availabilityBadge, '30s Preview');
    });

    test('Deezer /chart/0/tracks flat data[] shape also parses', () {
      final pl = DeezerChartCatalogProvider.parseChart({
        'data': [
          {
            'id': 7,
            'title': 'Flat Song',
            'duration': 180,
            'preview': 'https://cdn.example/flat.mp3',
            'artist': {'name': 'Flat Artist'},
            'album': {
              'title': 'Flat Album',
              'cover_medium': 'https://img/f.jpg',
            },
          },
        ],
      });
      expect(pl!.tracks.single.title, 'Flat Song');
      expect(pl.tracks.single.artist, 'Flat Artist');
    });

    test('Apple RSS parses storefront feed', () {
      final pl = AppleRssChartProvider.parseFeed({
        'feed': {
          'results': [
            {
              'id': '99',
              'name': 'Apple Song',
              'artistName': 'Apple Artist',
              'collectionName': 'Apple Album',
              'artworkUrl100': 'https://img/a.jpg',
              'genres': [
                {'name': 'Afrobeats'},
              ],
              'previews': [
                {'url': 'https://audio.example/p.m4a'},
              ],
            },
          ],
        },
      });
      final t = pl!.tracks.single;
      expect(t.title, 'Apple Song');
      expect(t.genre, 'Afrobeats');
      expect(t.previewUrl, contains('p.m4a'));
    });

    test('Audius trending marks downloadable tracks FreeMp3', () {
      final pl = AudiusDownloadableProvider.parseTrending({
        'data': [
          {
            'id': 'a1',
            'title': 'Free Track',
            'duration': 180,
            'genre': 'Electronic',
            'release_date': '2024-05-01',
            'downloadable': true,
            'user': {'name': 'Indie Artist'},
            'artwork': {'480x480': 'https://img/x.jpg'},
          },
          {
            'id': 'a2',
            'title': 'Locked Track',
            'downloadable': false,
            'user': {'name': 'Someone'},
          },
        ],
      });
      expect(pl!.tracks[0].availability, EchoAvailability.freeMp3Download);
      expect(pl.tracks[0].downloadUrl, contains('/tracks/a1/download'));
      expect(pl.tracks[0].year, 2024);
      expect(pl.tracks[1].availability, EchoAvailability.preview30sOnly);
      expect(pl.downloadableCount, 1);
    });

    test('IA search + file picker chooses largest MP3', () {
      final docs = InternetArchiveAudioProvider.parseSearch({
        'response': {
          'docs': [
            {
              'identifier': 'net-1',
              'title': 'Net Song',
              'creator': 'Net Artist',
            },
          ],
        },
      });
      expect(docs.single.identifier, 'net-1');

      final picked = InternetArchiveAudioProvider.pickAudioFile({
        'files': [
          {'name': 'small.mp3', 'size': '1000'},
          {'name': 'big.flac', 'size': '99999999'},
          {'name': 'big.mp3', 'size': '5000000'},
        ],
      });
      expect(picked?.fileName, 'big.mp3');
      expect(picked?.format, 'mp3');
    });

    test('custom JSON parser is tolerant', () {
      final tracks = CustomAndSelfHostedProvider.parseCustomJson({
        'tracks': [
          {
            'id': 'c1',
            'title': 'Custom Song',
            'artist': 'Custom Artist',
            'url': 'https://srv.example/x.flac',
            'artwork': 'https://srv.example/cover.jpg',
            'duration': 210,
          },
        ],
      });
      expect(tracks.single.title, 'Custom Song');
      expect(tracks.single.availability, EchoAvailability.transcodeToMp3);
      expect(tracks.single.coverArtUrl, contains('cover.jpg'));
    });

    test('subsonic songs carry authed stream and cover URLs', () {
      final tracks = CustomAndSelfHostedProvider.parseSubsonicSongs(
        {
          'subsonic-response': {
            'data': {
              'randomSongs': {
                'song': [
                  {
                    'id': 's1',
                    'title': 'Server Song',
                    'artist': 'Server Artist',
                    'album': 'Server Album',
                    'suffix': 'flac',
                    'coverArt': 'cov1',
                    'duration': 240,
                  },
                ],
              },
            },
          },
        },
        baseUrl: 'https://music.example.com/',
        auth: (salt: 'NaCl', token: 'tok123'),
        user: 'demo',
      );
      final t = tracks.single;
      expect(t.downloadUrl, contains('/rest/stream'));
      expect(t.downloadUrl, contains('t=tok123'));
      expect(t.coverArtUrl, contains('getCoverArt'));
      expect(t.availability, EchoAvailability.transcodeToMp3);
    });
  });

  group('EchoLibraryResolver', () {
    test('matches across case, punctuation and feat-clauses', () {
      final local = [_localSong(1, 'Calm Down', 'Rema')];
      final track = EchoCatalogTrack(
        id: 'x',
        title: 'Calm Down (feat. Theo James)',
        artist: 'REMA!',
        sourceName: 'Test',
        availability: EchoAvailability.preview30sOnly,
      );
      final out = EchoLibraryResolver.resolvePlaylists([
        _playlist('p', [track]),
      ], local);
      expect(out.single.tracks.single.isInLocalLibrary, isTrue);
      expect(out.single.tracks.single.availabilityBadge, 'In Library ✓');
    });

    test('free MP3 in library keeps combined badge', () {
      final local = [_localSong(1, 'Song a', 'Artist A')];
      final track = EchoCatalogTrack(
        id: 'x',
        title: 'Song A',
        artist: 'Artist A',
        sourceName: 'Test',
        downloadUrl: 'https://x.example/a.mp3',
        sourceFormat: 'mp3',
        availability: EchoAvailability.freeMp3Download,
      );
      EchoLibraryResolver.resolvePlaylists([
        _playlist('p', [track]),
      ], local);
      expect(track.availabilityBadge, 'Free MP3 · In Library ✓');
      expect(track.canDownloadMp3, isTrue);
    });
  });

  group('EchoDiscoverService cache', () {
    test('serves cache within TTL and refetches after expiry', () async {
      SharedPreferences.setMockInitialValues({});
      var now = DateTime(2026, 12, 22, 12);
      final fake = _FakeProvider([
        _playlist('p', [_track('t1')]),
      ]);
      final svc = EchoDiscoverService(providers: [fake], clock: () => now);
      await svc.fetchCharts('Global');
      await svc.fetchCharts('Global');
      expect(fake.calls, 1);
      now = now.add(const Duration(hours: 7));
      await svc.fetchCharts('Global');
      expect(fake.calls, 2);
    });

    test('offline mode never hits providers', () async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeProvider([
        _playlist('p', [_track('t1')]),
      ]);
      final svc = EchoDiscoverService(
        providers: [fake],
        clock: () => DateTime(2026, 12, 22, 12),
      );
      await svc.setOfflineMode(true);
      final out = await svc.fetchCharts('Global');
      expect(out, isEmpty);
      expect(fake.calls, 0);
    });

    test('playlist templates are empty in offline mode', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = EchoDiscoverService(providers: [_FakeProvider(const [])]);
      await svc.setOfflineMode(true);
      final out = await svc.fetchPlaylistTemplate('best_of');
      expect(out, isEmpty);
    });
  });

  group('EchoPlaylistDownloadManager', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('makaw_echo_dl_');
    });

    tearDown(() {
      for (var attempt = 0; attempt < 8; attempt++) {
        try {
          if (root.existsSync()) root.deleteSync(recursive: true);
          break;
        } catch (_) {
          sleep(const Duration(milliseconds: 120));
        }
      }
    });

    Future<EchoTrackJob> _awaitTrack(
      EchoPlaylistDownloadManager manager,
      String trackId,
    ) async {
      for (var i = 0; i < 120; i++) {
        final job = manager.jobs.isEmpty ? null : manager.jobs.first;
        final track =
            job?.tracks.where((t) => t.trackId == trackId).firstOrNull;
        if (track != null && track.status.isTerminal) return track;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      fail('Track $trackId did not reach a terminal state');
    }

    test('downloads, tags ID3+APIC, writes m3u8', () async {
      const audio = 'HELLOAUDIO';
      final manager = EchoPlaylistDownloadManager(
        journalDirOverride: root,
        targetRootOverride: root,
        clientFactory:
            () => MockClient((req) async {
              final path = req.url.path;
              if (path.contains('/cover')) {
                return http.Response.bytes([
                  0xFF,
                  0xD8,
                  0xFF,
                  0xE0,
                  1,
                  2,
                  3,
                ], 200);
              }
              if (path.contains('lrclib')) return http.Response('', 404);
              return http.Response.bytes(
                utf8.encode(audio),
                200,
                headers: {'etag': 'v1', 'content-length': '${audio.length}'},
              );
            }),
      );
      await manager.load();
      final track = _track('dl1', coverArtUrl: 'https://x.example/cover.jpg');
      final job = await manager.enqueuePlaylist(_playlist('pl1', [track]));
      final done = await _awaitTrack(manager, 'dl1');
      expect(done.status, EchoTrackJobStatus.completed);
      final file = File(done.finalPath!);
      expect(file.existsSync(), isTrue);
      final bytes = await file.readAsBytes();
      expect(String.fromCharCodes(bytes.sublist(0, 3)), 'ID3');
      expect(utf8.decode(bytes, allowMalformed: true), contains('TIT2'));
      expect(utf8.decode(bytes, allowMalformed: true), contains('APIC'));
      final m3u8 = File(p.join(job.folderPath, 'Chart pl1.m3u8'));
      for (var i = 0; i < 60 && !m3u8.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(m3u8.existsSync(), isTrue);
      expect(await m3u8.readAsString(), contains('#EXTM3U'));
      expect(await m3u8.readAsString(), contains(p.basename(done.finalPath!)));
      final tags = AudioTagEditorService.readMp3Id3Tags(file);
      expect(tags?.title, 'Song dl1');
      expect(tags?.artist, 'Artist dl1');
    });

    test('resumes from .part with Range + If-Range after restart', () async {
      final seenRanges = <String>[];
      final manager = EchoPlaylistDownloadManager(
        journalDirOverride: root,
        targetRootOverride: root,
        clientFactory:
            () => MockClient((req) async {
              seenRanges.add(req.headers['range'] ?? '');
              final range = req.headers['range'] ?? '';
              if (range == 'bytes=3-') {
                return http.Response.bytes(
                  utf8.encode('LOAUDIO'),
                  206,
                  headers: {'etag': 'v1', 'content-range': 'bytes 3-10/11'},
                );
              }
              return http.Response.bytes(
                utf8.encode('HELLOAUDIO'),
                200,
                headers: {'etag': 'v1'},
              );
            }),
      );
      // Seed journal + partial file exactly where the manager expects it.
      final folder = Directory(p.join(root.path, 'Chart plr'))..createSync();
      final stem = sanitizeEntryStem('Artist dlr - Song dlr');
      final partPath = p.join(folder.path, '$stem.mp3.part');
      File(partPath).writeAsStringSync('HEL');
      final seeded = EchoPlaylistJob(
        id: 'seed-job',
        title: 'Chart plr',
        folderPath: folder.path,
        createdAtMs: 1,
        tracks: [
          EchoTrackJob(
              trackId: 'dlr',
              title: 'Song dlr',
              artist: 'Artist dlr',
              album: 'Album dlr',
              sourceFormat: 'mp3',
              downloadUrl: 'https://example.com/song.mp3',
            )
            ..partPath = partPath
            ..etag = 'v1'
            ..bytesDone = 3,
        ],
      );
      final journal = File(p.join(root.path, 'echo-discover-queue.json'));
      await journal.writeAsString(jsonEncode([seeded.toJson()]));
      await manager.load();

      final done = await _awaitTrack(manager, 'dlr');
      expect(done.status, EchoTrackJobStatus.completed);
      expect(seenRanges, contains('bytes=3-'));
      final content = await File(done.finalPath!).readAsBytes();
      expect(String.fromCharCodes(content.sublist(0, 3)), 'ID3');
      final text = utf8.decode(content, allowMalformed: true);
      expect(text, contains('HELLOAUDIO'));
    });

    test('SkipExisting completes without any HTTP download', () async {
      var audioCalls = 0;
      final manager = EchoPlaylistDownloadManager(
        journalDirOverride: root,
        targetRootOverride: root,
        clientFactory:
            () => MockClient((req) async {
              audioCalls++;
              return http.Response.bytes(utf8.encode('HELLOAUDIO'), 200);
            }),
      );
      await manager.load();
      final playlist = _playlist('plskip', [_track('skip1')]);
      // Flat layout: singles land directly in the downloads root (no playlist subfolder).
      final stem = sanitizeEntryStem('Artist skip1 - Song skip1');
      File(p.join(root.path, '$stem.mp3')).writeAsStringSync('already here');

      await manager.enqueuePlaylist(playlist);
      final done = await _awaitTrack(manager, 'skip1');
      expect(done.status, EchoTrackJobStatus.skippedExisting);
      expect(audioCalls, 0);
    });

    test('legacy per-playlist subfolder file still SkipExisting after flattening', () async {
      var audioCalls = 0;
      final manager = EchoPlaylistDownloadManager(
        journalDirOverride: root,
        targetRootOverride: root,
        clientFactory: () => MockClient((req) async {
          audioCalls++;
          return http.Response.bytes(utf8.encode('HELLOAUDIO'), 200);
        }),
      );
      await manager.load();
      final legacyFolder = Directory(p.join(root.path, 'Chart pllegacy'))
        ..createSync(recursive: true);
      final stem = sanitizeEntryStem('Artist leg1 - Song leg1');
      File(p.join(legacyFolder.path, '$stem.mp3')).writeAsStringSync('legacy here');
      await manager.enqueuePlaylist(_playlist('pllegacy', [_track('leg1')]));
      final done = await _awaitTrack(manager, 'leg1');
      expect(done.status, EchoTrackJobStatus.skippedExisting);
      expect(done.finalPath, contains('Chart pllegacy'));
      expect(audioCalls, 0);
    });

    test('container sniffing identifies real formats from bytes', () {
      expect(
          EchoPlaylistDownloadManager.sniffExtensionForBytes(
              [0x49, 0x44, 0x33, 4, 0, 0]),
          '.mp3');
      expect(
          EchoPlaylistDownloadManager.sniffExtensionForBytes(
              [0xFF, 0xFB, 0x90, 0]),
          '.mp3');
      expect(
          EchoPlaylistDownloadManager.sniffExtensionForBytes(
              [0xFF, 0xF1, 0x50, 0x80]),
          '.aac');
      expect(
          EchoPlaylistDownloadManager.sniffExtensionForBytes(
              [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70]),
          '.m4a');
      expect(
          EchoPlaylistDownloadManager.sniffExtensionForBytes(
              [0x4F, 0x67, 0x67, 0x53, 0]),
          '.ogg');
      expect(
          EchoPlaylistDownloadManager.sniffExtensionForBytes(
              [0x66, 0x4C, 0x61, 0x43, 0]),
          '.flac');
      expect(
          EchoPlaylistDownloadManager.sniffExtensionForBytes(
              [0x1A, 0x45, 0xDF, 0xA3, 0]),
          '.webm');
      expect(
          EchoPlaylistDownloadManager.sniffExtensionForBytes(
              utf8.encode('HELLOAUDIO')),
          '');
    });

    test('sniffed AAC served as mp3 is not finalized as .mp3', () async {
      final manager = EchoPlaylistDownloadManager(
        journalDirOverride: root,
        targetRootOverride: root,
        clientFactory: () => MockClient((req) async {
          if (req.url.path.contains('lrclib')) {
            return http.Response('', 404);
          }
          return http.Response.bytes(
            [0xFF, 0xF1, 0x50, 0x80, 1, 2, 3, 4, 5, 6, 7, 8],
            200,
            headers: {'etag': 'v1'},
          );
        }),
      );
      await manager.load();
      final job = await manager.enqueuePlaylist(_playlist('plaac', [_track('aac1')]));
      final done = await _awaitTrack(manager, 'aac1');
      expect(done.status, EchoTrackJobStatus.completed);
      expect(done.finalPath, endsWith('.aac'));
      expect(File(done.finalPath!).parent.path, job.folderPath);
    });
  });

  group('Discover/Downloads widgets', () {
    testWidgets('Discover view lists chart tracks with badges', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final track = _track('w1');
      final fake = _FakeProvider([
        _playlist('wp', [track]),
      ]);
      final discover = EchoDiscoverService(
        providers: [fake],
        music: MusicPlayerService()..debugSkipAudioPlayerPlayback = true,
      );
      final music = MusicPlayerService()..debugSkipAudioPlayerPlayback = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EchoDiscoverView(discover: discover, music: music),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chart wp'), findsOneWidget);
      expect(
        find.text('Discover & Charts'),
        findsNothing,
      ); // tabs live in Echo page
      await tester.tap(find.text('Chart wp'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Free MP3'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Discover template chip loads playlist templates', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeProvider([
        _playlist('wp', [_track('w1')]),
      ]);
      final client = MockClient((req) async {
        if (req.url.path.contains('/search')) {
          final q = req.url.queryParameters['q'] ?? '';
          return http.Response(
            jsonEncode([
              {
                'type': 'playlist',
                'playlistId': 'PL-${q.hashCode}',
                'title': 'For $q',
                'author': 'Curator',
                'videoCount': 8,
              },
            ]),
            200,
          );
        }
        if (req.url.path.startsWith('/api/v1/playlists/')) {
          final pid = req.url.path.split('/').last;
          return http.Response(
            jsonEncode({
              'title': 'Best of Burna Boy',
              'author': 'Curator',
              'videos': [
                {
                  'type': 'video',
                  'videoId': 'v-$pid',
                  'title': 'Template Song',
                  'author': 'Burna Boy',
                  'lengthSeconds': 180,
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      final discover = EchoDiscoverService(
        providers: [fake],
        client: client,
        music: MusicPlayerService()..debugSkipAudioPlayerPlayback = true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EchoDiscoverView(
              discover: discover,
              music: MusicPlayerService()..debugSkipAudioPlayerPlayback = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Best of Artistes'), findsOneWidget);
      expect(find.text('Award Winning'), findsOneWidget);
      await tester.tap(find.text('Best of Artistes'));
      await tester.pumpAndSettle();
      expect(find.text('Best of Burna Boy'), findsWidgets);
      expect(find.text('Chart wp'), findsNothing);
      expect(tester.takeException(), isNull);
      // Toggling the selected template chip returns to charts.
      await tester.tap(find.text('Best of Artistes'));
      await tester.pumpAndSettle();
      expect(find.text('Chart wp'), findsOneWidget);
    });

    testWidgets(
      'Download Playlist stays in the sheet when already downloaded',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final manager = _InstantManager();
        final fake = _FakeProvider([
          _playlist('wp', [_track('crash1'), _track('crash2')]),
        ]);
        final discover = EchoDiscoverService(
          providers: [fake],
          manager: manager,
          music: MusicPlayerService()..debugSkipAudioPlayerPlayback = true,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EchoDiscoverView(
                discover: discover,
                music:
                    MusicPlayerService()..debugSkipAudioPlayerPlayback = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Chart wp'));
        await tester.pumpAndSettle();
        // A fully-saved playlist must update the sheet and keep it open.
        await tester.tap(find.textContaining('Download Playlist (MP3)'));
        await tester.pump(const Duration(milliseconds: 100));
        // A download must not pop the sheet or dispose the view underneath it.
        await tester.tap(find.textContaining('Download Playlist (MP3)'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        expect(find.textContaining('Download Playlist'), findsOneWidget);
        expect(find.text('Downloads placeholder'), findsNothing);
      },
    );

    testWidgets(
      'Downloads in sheet pops and does not crash when view is disposed',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final manager = _InstantManager();
        final fake = _FakeProvider([
          _playlist('wp', [_track('crash1'), _track('crash2')]),
        ]);
        final discover = EchoDiscoverService(
          providers: [fake],
          manager: manager,
          music: MusicPlayerService()..debugSkipAudioPlayerPlayback = true,
        );
        var showDiscover = true;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder:
                    (ctx, setState) =>
                        showDiscover
                            ? EchoDiscoverView(
                              discover: discover,
                              music:
                                  MusicPlayerService()
                                    ..debugSkipAudioPlayerPlayback = true,
                              onOpenDownloads:
                                  () => setState(() => showDiscover = false),
                            )
                            : const Center(
                              child: Text('Downloads placeholder'),
                            ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Chart wp'));
        await tester.pumpAndSettle();
        // Switch via the sheet's Downloads entry while the view is disposed
        // underneath the pop animation.
        final downloadsButton = find.widgetWithText(
          OutlinedButton,
          'Downloads',
        );
        await tester.ensureVisible(downloadsButton);
        await tester.tap(downloadsButton);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Downloads placeholder'), findsOneWidget);
      },
    );

    testWidgets('Downloads view shows empty state', (tester) async {
      final dir = Directory.systemTemp.createTempSync('makaw_echo_ui_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final manager = EchoPlaylistDownloadManager(
        journalDirOverride: dir,
        targetRootOverride: dir,
      );
      await tester.runAsync(() => manager.load());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EchoDownloadsView(
              manager: manager,
              music: MusicPlayerService()..debugSkipAudioPlayerPlayback = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No downloads yet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Discover content fixes', () {
    test(
      'Audius is_downloadable field drives MP3 saving; streams always playable',
      () {
        final pl = AudiusDownloadableProvider.parseTrending({
          'data': [
            {
              'id': 'd1',
              'title': 'Free Song',
              'duration': 200,
              'is_downloadable': true,
              'is_streamable': true,
              'user': {'name': 'Free Artist'},
              'stream': 'https://audius.example/stream/d1.mp3',
            },
            {
              'id': 'd2',
              'title': 'Stream Only',
              'duration': 210,
              'is_downloadable': false,
              'is_streamable': true,
              'user': {'name': 'Stream Artist'},
              'stream': {'url': 'https://cdn.example/signed/d2.mp3'},
            },
          ],
        });
        final free = pl!.tracks[0];
        expect(free.availability, EchoAvailability.freeMp3Download);
        expect(free.downloadUrl, contains('stream/d1.mp3'));
        final streamOnly = pl.tracks[1];
        expect(streamOnly.availability, EchoAvailability.preview30sOnly);
        expect(streamOnly.previewUrl, 'https://cdn.example/signed/d2.mp3');
        expect(streamOnly.canDownloadMp3, isFalse);
      },
    );

    test(
      'Apple chart entries gain previews via iTunes search enrichment',
      () async {
        final client = MockClient((req) async {
          if (req.url.host.contains('market-sensitive') ||
              req.url.path.contains('most-played')) {
            return http.Response(
              jsonEncode({
                'feed': {
                  'results': [
                    {
                      'id': 'a1',
                      'name': 'Chart Song',
                      'artistName': 'Chart Artist',
                      'artworkUrl100': 'https://img/100x100bb.jpg',
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'trackId': 55,
                  'trackName': 'Chart Song',
                  'artistName': 'Chart Artist',
                  'previewUrl': 'https://audio.example/preview.m4a',
                  'artworkUrl100': 'https://img2/100x100bb.jpg',
                },
              ],
            }),
            200,
          );
        });
        const provider = AppleRssChartProvider();
        final playlists = await provider.fetchPlaylists(
          region: 'Global',
          client: client,
        );
        final track = playlists.single.tracks.single;
        expect(track.previewUrl, 'https://audio.example/preview.m4a');
        expect(track.coverArtUrl, contains('600x600bb'));
        expect(track.availabilityBadge, '30s Preview');
      },
    );

    test(
      'Internet Archive provider uses /metadata/{id} and finds MP3 files',
      () async {
        final client = MockClient((req) async {
          if (req.url.path.contains('advancedsearch')) {
            return http.Response(
              jsonEncode({
                'response': {
                  'docs': [
                    {
                      'identifier': 'song1',
                      'title': 'IA Song',
                      'creator': 'IA Artist',
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (req.url.path == '/metadata/song1') {
            return http.Response(
              jsonEncode({
                'files': [
                  {'name': 'notes.txt', 'size': '10'},
                  {'name': 'track.mp3', 'size': '5000000'},
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });
        const provider = InternetArchiveAudioProvider();
        final playlists = await provider.fetchPlaylists(
          region: 'Global',
          client: client,
        );
        expect(
          playlists.single.tracks.single.downloadUrl,
          contains('/download/song1/track.mp3'),
        );
        expect(
          playlists.single.tracks.single.availability,
          EchoAvailability.freeMp3Download,
        );
      },
    );

    test('searchDiscover combines Deezer, Audius and iTunes results', () async {
      SharedPreferences.setMockInitialValues({});
      final client = MockClient((req) async {
        final host = req.url.host;
        if (host.contains('deezer')) {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 1,
                  'title': 'Deezer Hit',
                  'duration': 200,
                  'preview': 'https://cdn.example/d.mp3',
                  'artist': {'name': 'D Artist'},
                  'album': {
                    'title': 'D Album',
                    'cover_medium': 'https://img/d.jpg',
                  },
                },
              ],
            }),
            200,
          );
        }
        if (host.contains('audius')) {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'au1',
                  'title': 'Audius Hit',
                  'duration': 180,
                  'is_downloadable': true,
                  'user': {'name': 'Au Artist'},
                  'stream': 'https://audius.example/s.mp3',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'results': [
              {
                'trackId': 9,
                'trackName': 'Apple Hit',
                'artistName': 'Ap Artist',
                'previewUrl': 'https://audio.example/ap.m4a',
                'artworkUrl100': 'https://img/100x100bb.jpg',
                'trackTimeMillis': 190000,
              },
            ],
          }),
          200,
        );
      });
      final svc = EchoDiscoverService(providers: const [], client: client);
      final results = await svc.searchDiscover('hit');
      expect(results.tracks.length, 3);
      expect(results.tracks.where((t) => t.previewUrl != null).length, 3);
      expect(results.tracks.where((t) => t.canDownloadMp3).length, 1);
      expect(results.title, contains('hit'));
    });

    test(
      'fetchGenre merges Audius genre trending with IA term matches',
      () async {
        SharedPreferences.setMockInitialValues({});
        final client = MockClient((req) async {
          final path = req.url.path;
          if (path.contains('/tracks/trending')) {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'id': 'g1',
                    'title': 'Genre Song',
                    'duration': 200,
                    'is_downloadable': true,
                    'user': {'name': 'Genre Artist'},
                    'stream': {'url': 'https://cdn.example/g1.mp3'},
                  },
                ],
              }),
              200,
            );
          }
          if (path.contains('advancedsearch')) {
            return http.Response(
              jsonEncode({
                'response': {
                  'docs': [
                    {
                      'identifier': 'ia-g1',
                      'title': 'IA Genre Song',
                      'creator': 'IA Genre Artist',
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (path == '/metadata/ia-g1') {
            return http.Response(
              jsonEncode({
                'files': [
                  {'name': 'ia.mp3', 'size': '4000000'},
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });
        final svc = EchoDiscoverService(client: client);
        final playlist = await svc.fetchGenre('Electronic');
        expect(playlist.tracks.length, 2);
        expect(playlist.tracks.where((t) => t.canDownloadMp3).length, 2);
        expect(playlist.title, 'Electronic');
      },
    );

    test('EchoLocalCharts builds playable library charts', () {
      final songs = [
        for (var i = 0; i < 5; i++) _localSong(i, 'Local $i', 'Loc Artist'),
      ];
      final charts = EchoLocalCharts.build(
        songs: songs,
        playCounts: {songs[0].filePath: 9, songs[1].filePath: 3},
        lastPlayedMs: {songs[2].filePath: 2000, songs[0].filePath: 1000},
        favoriteIds: const [3],
        region: 'Global',
      );
      expect(charts.map((c) => c.title).toList(), [
        'Most Played',
        'Recently Played',
        'Favorites',
      ]);
      expect(charts.first.tracks.first.resolvedLocalPath, songs[0].filePath);
      expect(
        charts.first.tracks.first.availability,
        EchoAvailability.inLocalLibrary,
      );
      expect(charts.first.tracks.first.availabilityBadge, 'In Library ✓');
    });
  });
}
