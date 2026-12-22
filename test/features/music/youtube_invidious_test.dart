import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:makaw/features/music/data/services/echo_discover/echo_catalog.dart';
import 'package:makaw/features/music/data/services/echo_discover/echo_playlist_download_manager.dart';
import 'package:makaw/features/music/data/services/echo_discover/youtube_invidious_provider.dart';
import 'package:path/path.dart' as p;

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
          {'type': 'audio/webm; codecs="opus"', 'bitrate': 154000, 'url': 'https://x/opus.webm'},
          {'type': 'audio/mp4; codecs="mp4a.40.2"', 'bitrate': 130000, 'url': 'https://x/aac.m4a'},
          {'type': 'audio/mp4; codecs="mp4a.40.5"', 'bitrate': 50000, 'url': 'https://x/low.m4a'},
          {'type': 'video/mp4; codecs="avc1"', 'bitrate': 900000, 'url': 'https://x/v.mp4'},
        ],
      });
      expect(picked?.url, 'https://x/aac.m4a');
      expect(picked?.format, 'mp4');

      final opusOnly = YouTubeInvidiousProvider.pickBestAudio({
        'adaptiveFormats': [
          {'type': 'audio/webm; codecs="opus"', 'bitrate': 70000, 'url': 'https://x/o.webm'},
        ],
      });
      // Invidious returns bitrate as a string on some instances.
      final stringBitrate = YouTubeInvidiousProvider.pickBestAudio({
        'adaptiveFormats': [
          {'type': 'audio/mp4; codecs="mp4a.40.2"', 'bitrate': '130666', 'url': 'https://x/s.m4a'},
        ],
      });
      expect(stringBitrate?.bitrate, 130666);
      expect(opusOnly?.format, 'opus');
      expect(YouTubeInvidiousProvider.pickBestAudio({'adaptiveFormats': []}), isNull);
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

    test('resolveAudio extracts the winning stream URL', () async {
      final client = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'adaptiveFormats': [
              {'type': 'audio/mp4; codecs="mp4a.40.2"', 'bitrate': 128000, 'url': 'https://cdn.example/a.m4a'},
            ],
          }),
          200,
        );
      });
      const provider = YouTubeInvidiousProvider();
      final resolved = await provider.resolveAudio('abc123', client);
      expect(resolved?.url, 'https://cdn.example/a.m4a');
      expect(resolved?.format, 'mp4');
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
