import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:makaw/features/music/data/services/echo_discover/echo_catalog.dart';
import 'package:makaw/features/music/data/services/echo_discover/echo_playlist_download_manager.dart';
import 'package:makaw/features/music/data/services/echo_discover/youtube_invidious_provider.dart';

Map<String, dynamic> _videoItem({
  String id = 'abc123',
  String title = 'Test Song',
  int lengthSeconds = 200,
  String author = 'Test Artist',
}) =>
    {
      'type': 'video',
      'videoId': id,
      'title': title,
      'lengthSeconds': lengthSeconds,
      'author': author,
      'videoThumbnails': [
        {'url': 'https://i.ytimg.com/vi/$id/mqdefault.jpg', 'quality': 'medium', 'width': 320, 'height': 180},
        {'url': 'https://i.ytimg.com/vi/$id/hqdefault.jpg', 'quality': 'high', 'width': 480, 'height': 360},
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('YouTubeInvidiousProvider parsers', () {
    test('search items map to yt- tracks with resolve sentinels', () {
      final tracks = YouTubeInvidiousProvider.parseVideoItems(
        [_videoItem()],
        base: 'https://yt.example',
      );
      final t = tracks.single;
      expect(t.id, 'yt-abc123');
      expect(t.title, 'Test Song');
      expect(t.artist, 'Test Artist');
      expect(t.durationSeconds, 200);
      expect(t.coverArtUrl, contains('hqdefault'));
      expect(t.previewUrl, 'yt-resolve:abc123');
      expect(t.downloadUrl, 'yt-resolve:abc123');
      expect(t.availability, EchoAvailability.transcodeToMp3);
      expect(t.canDownloadMp3, isTrue);
      expect(t.sourceName, 'YouTube');
    });

    test('requireDuration filters livestreams/trending junk', () {
      final tracks = YouTubeInvidiousProvider.parseVideoItems(
        [_videoItem(id: 'live1', lengthSeconds: 0), _videoItem(id: 'ok1')],
        base: 'https://yt.example',
        requireDuration: true,
      );
      expect(tracks.map((t) => t.id), ['yt-ok1']);
    });

    test('pickBestAudio prefers highest AAC/mp4, falls back to opus', () {
      final picked = YouTubeInvidiousProvider.pickBestAudio({
        'adaptiveFormats': [
          {'type': 'audio/webm; codecs="opus"', 'bitrate': 154000, 'url': 'https://x/opus.webm', 'itag': 251},
          {'type': 'audio/mp4; codecs="mp4a.40.2"', 'bitrate': 130000, 'url': 'https://x/aac.m4a', 'itag': 140},
          {'type': 'audio/mp4; codecs="mp4a.40.5"', 'bitrate': 50000, 'url': 'https://x/low.m4a', 'itag': 139},
          {'type': 'video/mp4; codecs="avc1"', 'bitrate': 900000, 'url': 'https://x/v.mp4', 'itag': 134},
        ],
      });
      expect(picked?.url, 'https://x/aac.m4a');
      expect(picked?.format, 'm4a');
      expect(picked?.itag, 140);

      final opusOnly = YouTubeInvidiousProvider.pickBestAudio({
        'adaptiveFormats': [
          {'type': 'audio/webm; codecs="opus"', 'bitrate': 70000, 'url': 'https://x/o.webm', 'itag': 249},
        ],
      });
      // Invidious returns bitrate as a string on some instances.
      final stringBitrate = YouTubeInvidiousProvider.pickBestAudio({
        'adaptiveFormats': [
          {'type': 'audio/mp4; codecs="mp4a.40.2"', 'bitrate': '130666', 'url': 'https://x/s.m4a', 'itag': '140'},
        ],
      });
      expect(stringBitrate?.bitrate, 130666);
      expect(opusOnly?.format, 'opus');
      expect(YouTubeInvidiousProvider.pickBestAudio({'adaptiveFormats': []}), isNull);
    });

    test('proxiedAudioUrl targets the instance latest_version with local=true', () {
      final url = YouTubeInvidiousProvider.proxiedAudioUrl(
        instanceBase: 'https://yt.example',
        videoId: 'VID1',
        itag: 140,
      );
      expect(url,
          'https://yt.example/latest_version?id=VID1&itag=140&local=true');
    });
  });

  group('YouTubeInvidiousProvider fetch', () {
    test('trending junk falls back to search results', () async {
      final client = MockClient((req) async {
        if (req.url.path.contains('/trending')) {
          return http.Response(
            jsonEncode([_videoItem(id: 'live1', lengthSeconds: 0)]),
            200,
          );
        }
        if (req.url.path.contains('/search')) {
          return http.Response(jsonEncode([_videoItem(id: 'song9')]), 200);
        }
        return http.Response('{}', 404);
      });
      const provider = YouTubeInvidiousProvider();
      final playlists =
          await provider.fetchPlaylists(region: 'Nigeria', client: client);
      expect(playlists.single.sourceName, 'YouTube');
      expect(playlists.single.tracks.single.id, 'yt-song9');
    });

    test('resolveAudio falls back to the direct URL when the proxy fails probing', () async {
      final client = MockClient((req) async {
        if (req.url.path.contains('/latest_version')) {
          return http.Response('', 403);
        }
        if (req.url.path.contains('/videos/')) {
          return http.Response(
            jsonEncode({
              'adaptiveFormats': [
                {'type': 'audio/mp4; codecs="mp4a.40.2"', 'bitrate': 128000, 'itag': 140, 'url': 'https://cdn.example/a.m4a'},
              ],
            }),
            200,
          );
        }
        return http.Response.bytes([0], 206);
      });
      const provider = YouTubeInvidiousProvider();
      final resolved = await provider.resolveAudio('abc123', client);
      expect(resolved?.url, 'https://cdn.example/a.m4a');
    });

    test('resolveAudio returns the instance-proxied stream URL', () async {
      final client = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'adaptiveFormats': [
              {'type': 'audio/mp4; codecs="mp4a.40.2"', 'bitrate': 128000, 'itag': 140, 'url': 'https://cdn.example/a.m4a'},
            ],
          }),
          200,
        );
      });
      const provider = YouTubeInvidiousProvider();
      final resolved = await provider.resolveAudio('abc123', client);
      expect(resolved?.url, contains('/latest_version?id=abc123&itag=140&local=true'));
      expect(resolved?.format, 'm4a');
    });
  });

  group('YouTubeInvidiousProvider playlists', () {
    test('playlist summaries parse id/title/author/count/thumb', () {
      final out = YouTubeInvidiousProvider.parsePlaylistSummaries([
        {
          'type': 'playlist',
          'playlistId': 'PL123',
          'title': 'Afrobeats Hits',
          'author': 'DJ Mix',
          'videoCount': '50',
          'playlistThumbnail': 'https://i.ytimg.com/pl.jpg',
        },
        {'type': 'video', 'videoId': 'abc', 'title': 'ignored'},
      ]);
      expect(out.length, 1);
      expect(out.single.id, 'PL123');
      expect(out.single.title, 'Afrobeats Hits');
      expect(out.single.videoCount, 50);
      expect(out.single.thumbnail, 'https://i.ytimg.com/pl.jpg');
    });

    test('expandPlaylist turns videos into individual tracks', () async {
      final client = MockClient((req) async {
        if (req.url.path.startsWith('/api/v1/playlists/')) {
          return http.Response(
            jsonEncode({
              'title': 'Naija Mix',
              'author': 'Makaw DJ',
              'videos': [
                {
                  'type': 'video',
                  'videoId': 'v1',
                  'title': 'Track One',
                  'author': 'Artist One',
                  'lengthSeconds': 201,
                },
                {
                  'type': 'video',
                  'videoId': 'v2',
                  'title': 'Track Two',
                  'author': 'Artist Two',
                  'lengthSeconds': 187,
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      const provider = YouTubeInvidiousProvider();
      final pl = await provider.expandPlaylist(
        (id: 'PL123', title: 'fallback', author: '', videoCount: 2, thumbnail: null),
        client,
      );
      expect(pl, isNotNull);
      expect(pl!.id, 'yt-pl-PL123');
      expect(pl.title, 'Naija Mix');
      expect(pl.tracks.length, 2);
      expect(pl.tracks.first.id, 'yt-v1');
      expect(pl.tracks.first.album, 'Naija Mix');
      expect(pl.tracks.first.canDownloadMp3, isTrue);
      expect(pl.supportsFullMp3, isTrue);
    });

    test('fetchCatalogPlaylists expands one playlist per category', () async {
      final client = MockClient((req) async {
        final path = req.url.path;
        if (path.contains('/search')) {
          final q = req.url.queryParameters['q'] ?? '';
          return http.Response(
            jsonEncode([
              {
                'type': 'playlist',
                'playlistId': 'PL-${q.replaceAll(' ', '_')}',
                'title': 'Playlist for $q',
                'author': 'Curator',
                'videoCount': 10,
              },
            ]),
            200,
          );
        }
        if (path.startsWith('/api/v1/playlists/')) {
          final pid = path.split('/').last;
          return http.Response(
            jsonEncode({
              'title': 'Expanded $pid',
              'author': 'Curator',
              'videos': [
                {
                  'type': 'video',
                  'videoId': 'vid-$pid',
                  'title': 'Song $pid',
                  'author': 'Artist',
                  'lengthSeconds': 180,
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      const provider = YouTubeInvidiousProvider();
      final out = await provider.fetchCatalogPlaylists(
          region: 'Global', client: client);
      expect(out.length, YouTubeInvidiousProvider.homeCategoriesFor('Global').length);
      for (final pl in out) {
        expect(pl.sourceName, 'YouTube');
        expect(pl.tracks, isNotEmpty);
        expect(pl.tracks.first.album, startsWith('Expanded '));
      }
      expect(out.every((p) => p.category == 'Playlists'), isTrue);
    });
  });

  group('YouTubeInvidiousProvider templates', () {
    test('template tables are region-aware', () {
      expect(YouTubeInvidiousProvider.playlistTemplates.keys,
          containsAll(['best_of', 'top_year', 'awards']));
      expect(YouTubeInvidiousProvider.regionArtistes['Nigeria'],
          contains('Burna Boy'));
      expect(YouTubeInvidiousProvider.regionArtistes['UK'], contains('Adele'));
      expect(
          YouTubeInvidiousProvider.awardQueries('Nigeria', year: 2026).first,
          contains('Headies'));
      expect(YouTubeInvidiousProvider.awardQueries('US', year: 2026).first,
          contains('Grammy'));
      expect(
          YouTubeInvidiousProvider.awardQueries('Global', year: 2026)
              .every((q) => q.contains('2026') || q.contains('2025')),
          isTrue);
    });

    test('fetchTemplate best_of expands one playlist per region artiste',
        () async {
      final queries = <String>[];
      final client = MockClient((req) async {
        if (req.url.path.contains('/search')) {
          final q = req.url.queryParameters['q'] ?? '';
          queries.add(q);
          return http.Response(
            jsonEncode([
              {
                'type': 'playlist',
                'playlistId': 'PL-${queries.length}',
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
              'title': 'Expanded $pid',
              'author': 'Curator',
              'videos': [
                {
                  'type': 'video',
                  'videoId': 'v-$pid',
                  'title': 'Song $pid',
                  'author': 'Artist',
                  'lengthSeconds': 180,
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      const provider = YouTubeInvidiousProvider();
      final out = await provider.fetchTemplate('best_of',
          region: 'Nigeria', client: client);
      expect(queries.length, 8);
      expect(queries.first, contains('Burna Boy'));
      expect(out.length, 8);
      expect(out.every((p) => p.sourceName == 'YouTube'), isTrue);
      expect(out.first.tracks.single.id, startsWith('yt-v-PL-'));
      expect(out.first.supportsFullMp3, isTrue);
    });

    test('fetchTemplate awards and top_year use their query families',
        () async {
      final queries = <String>[];
      final client = MockClient((req) async {
        if (req.url.path.contains('/search')) {
          final q = req.url.queryParameters['q'] ?? '';
          queries.add(q);
          return http.Response(
            jsonEncode([
              {
                'type': 'playlist',
                'playlistId': 'PL-${queries.length}',
                'title': 'For $q',
                'author': 'Curator',
                'videoCount': 10,
              },
            ]),
            200,
          );
        }
        if (req.url.path.startsWith('/api/v1/playlists/')) {
          final pid = req.url.path.split('/').last;
          return http.Response(
            jsonEncode({
              'title': 'Expanded $pid',
              'author': 'Curator',
              'videos': [
                {
                  'type': 'video',
                  'videoId': 'v-$pid',
                  'title': 'Song $pid',
                  'author': 'Artist',
                  'lengthSeconds': 200,
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      const provider = YouTubeInvidiousProvider();
      final awards = await provider.fetchTemplate('awards',
          region: 'US', client: client);
      expect(awards.length, 6);
      expect(queries.any((q) => q.contains('Grammy')), isTrue);
      queries.clear();
      final top = await provider.fetchTemplate('top_year',
          region: 'Global', client: client);
      expect(top.length, 8);
      expect(queries.first, contains('Top Afrobeats songs of'));
    });
  });

  group('EchoPlaylistDownloadManager stream resolver', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('makaw_yt_dl_');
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

    test('yt-resolve sentinel resolves fresh URL before download', () async {
      final manager = EchoPlaylistDownloadManager(
        journalDirOverride: root,
        targetRootOverride: root,
        clientFactory: () => MockClient((req) async {
          if (req.url.host == 'cdn.example') {
            return http.Response.bytes(utf8.encode('FAKEAUDIO'), 200,
                headers: {'etag': 'v1', 'content-length': '9'});
          }
          return http.Response('', 404);
        }),
        onResolveStream: (videoId) async {
          expect(videoId, 'VID1');
          return (url: 'https://cdn.example/a.m4a', format: 'mp4');
        },
      );
      await manager.load();
      final track = EchoCatalogTrack(
        id: 'yt-VID1',
        title: 'YT Song',
        artist: 'YT Artist',
        sourceName: 'YouTube',
        downloadUrl: 'yt-resolve:VID1',
        previewUrl: 'yt-resolve:VID1',
        sourceFormat: 'mp4',
        availability: EchoAvailability.transcodeToMp3,
      );
      final playlist = EchoCuratedPlaylist(
        id: 'yt-pl',
        title: 'YT Playlist',
        sourceName: 'YouTube',
        supportsFullMp3: true,
        tracks: [track],
      );
      await manager.enqueuePlaylist(playlist);

      EchoTrackJob? done;
      for (var i = 0; i < 120; i++) {
        final job = manager.jobs.isEmpty ? null : manager.jobs.first;
        final t = job?.tracks.where((e) => e.trackId == 'yt-VID1').firstOrNull;
        if (t != null && t.status.isTerminal) {
          done = t;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(done, isNotNull);
      expect(done!.status, EchoTrackJobStatus.completed,
          reason: done.error);
      expect(File(done.finalPath!).existsSync(), isTrue);
      // Host has no FFmpegKit: native AAC (.m4a container bytes) saved.
      expect(done.finalPath, endsWith('.mp4'));
    });
  });
}
