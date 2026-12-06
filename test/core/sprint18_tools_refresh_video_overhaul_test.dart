import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:makaw/features/media/application/online_subtitle_service.dart';
import 'package:makaw/features/media/application/subtitle_cue_index.dart';
import 'package:makaw/features/media/application/tvmaze_catalog_service.dart';
import 'package:makaw/features/media/application/video_series_continuity.dart';
import 'package:makaw/features/media/domain/entities/video_file_info.dart';
import 'package:makaw/features/media/presentation/widgets/in_video_acquisition_sheet.dart';
import 'package:makaw/features/music/application/audio_tag_editor_service.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Music & Media Tool Audits & Fixes', () {
    test('AudioTagEditorService round-trips TRCK alongside full ID3v2.3 tags cleanly', () async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_trck_id3_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final audio = Uint8List.fromList(List<int>.filled(512, 0xAA));
      final mp3 = File(p.join(tmpDir.path, 'track.mp3'))..writeAsBytesSync(audio);

      final ok = await AudioTagEditorService.writeMp3Id3Tags(
        mp3,
        const AudioTagMetadata(
          title: 'Essence',
          artist: 'Wizkid',
          album: 'Made in Lagos',
          year: '2020',
          genre: 'Afropop',
          trackNumber: '11',
        ),
      );
      expect(ok, isTrue);

      final read = AudioTagEditorService.readMp3Id3Tags(mp3);
      expect(read, isNotNull);
      expect(read!.title, 'Essence');
      expect(read.artist, 'Wizkid');
      expect(read.album, 'Made in Lagos');
      expect(read.year, '2020');
      expect(read.genre, 'Afropop');
      expect(read.trackNumber, '11');
    });

    test('MusicPlayerService.renameSongFile renames without double extension, blocks collisions & migrates metadata', () async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_rename_song_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final f1 = File(p.join(tmpDir.path, 'draft_name.mp3'))
        ..writeAsBytesSync([0xFF, 0xFB, 0x90, 0x64, 1, 2, 3, 4]);
      final existing = File(p.join(tmpDir.path, 'collision.mp3'))
        ..writeAsBytesSync([0xFF, 0xFB, 0x90, 0x64, 9, 9, 9, 9]);

      final svc = MusicPlayerService();
      addTearDown(svc.dispose);
      final song = SongInfo(
        id: 50,
        title: 'My Track',
        artist: 'Artist',
        album: 'Album',
        filePath: f1.path,
        duration: 150000,
        size: f1.lengthSync(),
      );
      svc.setSongsForTest([song]);
      await svc.setLyricsOffsetForSong(song.filePath, 500);
      await svc.updateSongTags(
        song,
        title: 'Updated Name',
        artist: 'Artist',
        album: 'Album',
        trackNumber: '3',
      );

      // Passing "clean_name.mp3" must NOT create "clean_name.mp3.mp3".
      final renamed = await svc.renameSongFile(song, 'clean_name.mp3');
      expect(renamed, isNotNull);
      expect(p.basename(renamed!.filePath), 'clean_name.mp3');
      expect(File(renamed.filePath).existsSync(), isTrue);
      expect(f1.existsSync(), isFalse);
      expect(svc.lyricsOffsetForSong(renamed.filePath), 500);
      expect(svc.tagOverrideForSong(renamed.filePath)?.trackNumber, '3');

      // Collision returns null without overwriting existing target.
      final collide = await svc.renameSongFile(renamed, 'collision');
      expect(collide, isNull);
      expect(existing.readAsBytesSync().last, 9);
    });

    test('Dead stubs (writeMetadata channel, raw deleteSync/renameSync, Cast/AudioTrack dead toasts) are removed from UI pages', () {
      final musicPage = File('lib/features/music/presentation/pages/music_player_page.dart').readAsStringSync();
      final playlistPage = File('lib/features/music/presentation/pages/music_playlist_page.dart').readAsStringSync();
      final videoPage = File('lib/features/media/presentation/pages/video_player_page.dart').readAsStringSync();

      expect(musicPage, isNot(contains('writeMetadata')));
      expect(musicPage, isNot(contains('renameSync(')));
      expect(musicPage, isNot(contains('.deleteSync(')));
      expect(playlistPage, isNot(contains('.deleteSync(')));
      expect(videoPage, isNot(contains('Cast not supported on this device')));
      expect(videoPage, isNot(contains('Audio track not available')));
    });
  });

  group('Pull-to-Refresh Single-Spinner Architecture', () {
    test('VideoPlayerWidget removes nested outer RefreshIndicator and gates scan progress bars cleanly', () {
      final videoPage = File('lib/features/media/presentation/pages/video_player_page.dart').readAsStringSync();
      final buildBodyStart = videoPage.indexOf('Widget _buildBody()');
      final buildBodyEnd = videoPage.indexOf('Widget _buildFullPlayer()', buildBodyStart);
      final buildBodySrc = videoPage.substring(buildBodyStart, buildBodyEnd);
      expect(buildBodySrc, isNot(contains('RefreshIndicator')));
      expect(videoPage, contains('_service.isScanning && !_isPullRefreshing'));

      final musicPage = File('lib/features/music/presentation/pages/music_player_page.dart').readAsStringSync();
      expect(musicPage, contains('_service.isScanning && !_isPullRefreshing'));

      final docPage = File('lib/features/documents/presentation/pages/document_page.dart').readAsStringSync();
      expect(docPage, contains('_service.isScanning && !_isPullRefreshing'));

      final foldersPage = File('lib/features/documents/presentation/pages/folders_page.dart').readAsStringSync();
      expect(foldersPage, contains('_loading && _entries.isEmpty'));
    });
  });

  group('VD0/VD1/VD2 — Real Next Episode, TVMaze Reconciliation, Discover & In-Video Grabber', () {
    test('single local S01E10 surfaces missing S01E01..E09 and nextEpisodeToGet S01E11 (not owned S01E10)', () {
      final videos = [
        VideoFileInfo(
          id: 1,
          filePath: '/storage/Movies/S.W.A.T. Exiles - S01E10.mp4',
          fileName: 'S.W.A.T. Exiles - S01E10.mp4',
          folder: 'Movies',
          fileSize: 500000000,
        ),
      ];
      final summary = VideoSeriesContinuityEngine.summarizeSeries(videos);
      expect(summary, isNotNull);
      expect(summary!.nextEpisodeToGet, 'S01E11');
      expect(summary.missingEpisodeCodes, contains('S01E01'));
      expect(summary.missingEpisodeCodes, contains('S01E09'));
      expect(summary.missingEpisodeCodes, isNot(contains('S01E10')));
    });

    test('TvMazeCatalogService.reconcileEpisodes distinguishes missing earlier, next aired, and upcoming', () {
      final local = VideoSeriesContinuityEngine.summarizeSeries([
        VideoFileInfo(
          id: 10,
          filePath: '/storage/Movies/Severance.S02E02.mkv',
          fileName: 'Severance.S02E02.mkv',
          folder: 'Severance',
          fileSize: 400000000,
        ),
      ])!;

      final remote = TvMazeShowSummary(
        id: 44933,
        name: 'Severance',
        episodes: const [
          TvMazeEpisodeInfo(name: 'Hello, Ms. Cobel', season: 2, number: 1, airdate: '2026-01-17'),
          TvMazeEpisodeInfo(name: 'Goodbye, Mrs. Selvig', season: 2, number: 2, airdate: '2026-01-24'),
          TvMazeEpisodeInfo(name: 'Who Is Alive?', season: 2, number: 3, airdate: '2026-01-31'),
          TvMazeEpisodeInfo(name: 'Woe\'s Hollow', season: 2, number: 4, airdate: '2026-12-28'),
        ],
      );

      final report = TvMazeCatalogService.reconcileEpisodes(
        localSeries: local,
        remoteShow: remote,
        now: DateTime(2026, 12, 6),
      );
      expect(report.missingEarlierAired.map((e) => e.episodeCode), ['S02E01']);
      expect(report.nextAiredToDownload.map((e) => e.episodeCode), ['S02E03']);
      expect(report.nextUpcoming?.episodeCode, 'S02E04');
    });

    test('searchShows & fetchRecommendedShows rank by genre match, parse posters & block private queries', () async {
      final client = MockClient((req) async {
        if (req.url.path == '/search/shows') {
          return http.Response(
            jsonEncode([
              {
                'show': {
                  'id': 1,
                  'name': 'Dark',
                  'premiered': '2017-12-01',
                  'genres': ['Drama', 'Mystery', 'Sci-Fi'],
                  'rating': {'average': 8.9},
                  'image': {'medium': 'https://static.tvmaze.com/dark.jpg'},
                },
              },
            ]),
            200,
          );
        }
        return http.Response(
          jsonEncode([
            {
              'id': 2,
              'name': 'RomCom Demo',
              'genres': ['Comedy'],
              'rating': {'average': 8.2},
            },
            {
              'id': 3,
              'name': 'SciFi Thriller',
              'genres': ['Sci-Fi', 'Thriller'],
              'rating': {'average': 8.0},
              'image': {'medium': 'https://static.tvmaze.com/scifi.jpg'},
            },
          ]),
          200,
        );
      });

      final svc = TvMazeCatalogService(client: client);
      expect(await svc.searchShows('Incognito secret'), isEmpty);

      final searched = await svc.searchShows('Dark');
      expect(searched, hasLength(1));
      expect(searched.first.posterUrl, 'https://static.tvmaze.com/dark.jpg');
      expect(searched.first.rating, 8.9);

      final recs = await svc.fetchRecommendedShows(preferredGenres: const ['Sci-Fi']);
      expect(recs, hasLength(2));
      expect(recs.first.name, 'SciFi Thriller');
    });

    test('InVideoAcquisitionSheet classifies direct media URLs and formats organized filenames', () {
      expect(
        InVideoAcquisitionSheet.isDirectMediaUrl('https://cdn.example.org/videos/ep10.mp4?token=1'),
        isTrue,
      );
      expect(
        InVideoAcquisitionSheet.isDirectMediaUrl('https://example.com/watch/series-ep10'),
        isFalse,
      );
      expect(
        InVideoAcquisitionSheet.isDirectMediaUrl('javascript:alert(1)'),
        isFalse,
      );
      expect(
        InVideoAcquisitionSheet.buildSuggestedEpisodeName(
          title: 'S.W.A.T. Exiles',
          episodeCode: 'S01E11',
          episodeName: 'Clean Start',
        ),
        'S.W.A.T. Exiles - S01E11 - Clean Start',
      );
    });

    test('InVideoAcquisitionSheet computes series/movie budgets, fitsSizeBudget & codec/resolution hints', () {
      expect(InVideoAcquisitionSheet.defaultBudgetMb(episodeCode: 'S01E11'), 200);
      expect(InVideoAcquisitionSheet.defaultBudgetMb(episodeCode: null), 400);
      expect(InVideoAcquisitionSheet.defaultBudgetMb(episodeCode: '   '), 400);

      const mb = 1024 * 1024;
      expect(InVideoAcquisitionSheet.fitsSizeBudget(null, maxBudgetMb: 200), isFalse);
      expect(InVideoAcquisitionSheet.fitsSizeBudget(0, maxBudgetMb: 200), isFalse);
      expect(InVideoAcquisitionSheet.fitsSizeBudget(200 * mb, maxBudgetMb: 200), isTrue);
      expect(InVideoAcquisitionSheet.fitsSizeBudget(200 * mb + 1, maxBudgetMb: 200), isFalse);
      expect(InVideoAcquisitionSheet.fitsSizeBudget(400 * mb, maxBudgetMb: 400), isTrue);
      expect(InVideoAcquisitionSheet.fitsSizeBudget(400 * mb + 1, maxBudgetMb: 400), isFalse);

      expect(InVideoAcquisitionSheet.formatSizeMb(512 * 1024), '512 KB');
      expect(InVideoAcquisitionSheet.formatSizeMb(148 * mb), '148 MB');
      expect(InVideoAcquisitionSheet.formatSizeMb(1536 * mb), '1.50 GB');

      final hevc720 = InVideoAcquisitionSheet.classifyStreamHints(
        'https://cdn.example.org/Show.S01E02.720p.x265.mkv',
      );
      expect(hevc720.resolution, '720p');
      expect(hevc720.codec, 'HEVC/x265');
      expect(hevc720.isCompactCodec, isTrue);

      final av11080 = InVideoAcquisitionSheet.classifyStreamHints(
        'https://cdn.example.org/Movie.2026.1080p.AV1.mp4',
      );
      expect(av11080.resolution, '1080p');
      expect(av11080.codec, 'AV1');

      final h264 = InVideoAcquisitionSheet.classifyStreamHints(
        'https://cdn.example.org/Clip.480p.H.264.mp4',
      );
      expect(h264.resolution, '480p');
      expect(h264.codec, 'H.264/x264');
    });

    test('UserVideoSource defaults empty, validates schemes & round-trips user-pinned sources', () async {
      expect(await UserVideoSource.loadAll(), isEmpty);
      expect(
        UserVideoSource.create(label: 'Bad', rawUrl: 'javascript:alert(1)'),
        isNull,
      );
      expect(
        UserVideoSource.create(label: 'Empty', rawUrl: '   '),
        isNull,
      );

      final created = UserVideoSource.create(
        label: 'My Source',
        rawUrl: 'media.example.org/search?q={query}',
      );
      expect(created, isNotNull);
      expect(created!.urlTemplate, 'https://media.example.org/search?q={query}');
      expect(
        created.resolveUrl('Dark S01E02'),
        'https://media.example.org/search?q=Dark+S01E02',
      );

      await UserVideoSource.saveAll([created]);
      final reloaded = await UserVideoSource.loadAll();
      expect(reloaded, hasLength(1));
      expect(reloaded.first.label, 'My Source');
      expect(reloaded.first.urlTemplate, created.urlTemplate);
    });
  });

  group('Online Subtitle Search & Download Fix', () {
    test('parseQuery & suggestSearchQuery clean noisy release filenames cleanly', () {
      final ep = OnlineSubtitleService.parseQuery(
        'SWAT.Exiles.S01E03.720p.WEB-DL.x265.(SampleHost.com).mp4',
      );
      expect(ep.cleanTitle, 'SWAT Exiles');
      expect(ep.season, 1);
      expect(ep.episode, 3);
      expect(ep.isEpisode, isTrue);
      expect(
        OnlineSubtitleService.suggestSearchQuery(
          'SWAT.Exiles.S01E03.720p.WEB-DL.x265.(SampleHost.com).mp4',
        ),
        'SWAT Exiles S01E03',
      );

      final movie = OnlineSubtitleService.parseQuery(
        'Inception.2010.1080p.BluRay.(MediaMirror.tv).mkv',
      );
      expect(movie.cleanTitle, 'Inception');
      expect(movie.year, 2010);
      expect(movie.isEpisode, isFalse);
      expect(
        OnlineSubtitleService.suggestSearchQuery(
          'Inception.2010.1080p.BluRay.(MediaMirror.tv).mkv',
        ),
        'Inception 2010',
      );

      final tracker = OnlineSubtitleService.parseQuery(
        'Tracker - S04E08 HD (ReleaseMirror.Com) otv-5fgvd.mp4',
      );
      expect(tracker.cleanTitle, 'Tracker');
      expect(tracker.season, 4);
      expect(tracker.episode, 8);
      expect(
        OnlineSubtitleService.suggestSearchQuery(
          'Tracker - S04E08 HD (ReleaseMirror.Com) otv-5fgvd.mp4',
        ),
        'Tracker S04E08',
      );

      final darkMatter = OnlineSubtitleService.parseQuery(
        'Dark Matter 2024 - S02E01 HD (ReleaseMirror.Com) otv-k64mg.mp4',
      );
      expect(darkMatter.cleanTitle, 'Dark Matter');
      expect(darkMatter.year, 2024);
      expect(darkMatter.season, 2);
      expect(darkMatter.episode, 1);
      expect(
        OnlineSubtitleService.suggestSearchQuery(
          'Dark Matter 2024 - S02E01 HD (ReleaseMirror.Com) otv-k64mg.mp4',
        ),
        'Dark Matter S02E01',
      );
    });

    test('isBlockedQuery rejects Private, Incognito, and credential tokens', () {
      expect(OnlineSubtitleService.isBlockedQuery(''), isTrue);
      expect(OnlineSubtitleService.isBlockedQuery('Incognito Clip'), isTrue);
      expect(OnlineSubtitleService.isBlockedQuery('.makaw_private_downloads video'), isTrue);
      expect(OnlineSubtitleService.isBlockedQuery('api.env secrets'), isTrue);
      expect(OnlineSubtitleService.isBlockedQuery('Dark S01E01'), isFalse);
    });

    test('search resolves IMDb suggest & TVMaze fallback then filters OpenSubtitles v3', () async {
      final svc = OnlineSubtitleService(
        client: MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('v3.sg.media-imdb.com/suggestion/x/swat')) {
            return http.Response(
              jsonEncode({
                'd': [
                  {'id': 'tt36984433', 'l': 'S.W.A.T. Exiles', 'qid': 'tvSeries'},
                ],
              }),
              200,
            );
          }
          if (url.contains('v3.sg.media-imdb.com/suggestion/x/dark')) {
            return http.Response(jsonEncode({'d': []}), 200);
          }
          if (url.contains('api.tvmaze.com/singlesearch/shows')) {
            return http.Response(
              jsonEncode({
                'name': 'Dark',
                'externals': {'imdb': 'tt5753856'},
              }),
              200,
            );
          }
          if (url.contains('/subtitles/series/tt36984433:1:3.json')) {
            return http.Response(
              jsonEncode({
                'subtitles': [
                  {
                    'id': '1',
                    'url': 'https://subs5.strem.io/en/file/1',
                    'lang': 'eng',
                    'SubEncoding': 'UTF-8',
                    'subtitleFileName': 'SWAT.Exiles.S01E03.srt',
                  },
                  {
                    'id': '2',
                    'url': 'https://subs5.strem.io/fr/file/2',
                    'lang': 'fre',
                    'SubEncoding': 'UTF-8',
                    'subtitleFileName': 'SWAT.Exiles.S01E03.fr.srt',
                  },
                ],
              }),
              200,
            );
          }
          if (url.contains('/subtitles/series/tt5753856:1:1.json')) {
            return http.Response(
              jsonEncode({
                'subtitles': [
                  {
                    'id': '3',
                    'url': 'https://subs5.strem.io/en/file/3',
                    'lang': 'eng',
                    'SubEncoding': 'UTF-8',
                    'subtitleFileName': 'Dark.S01E01.srt',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(svc.close);

      final engOnly = await svc.search('SWAT Exiles S01E03', language: 'English');
      expect(engOnly, hasLength(1));
      expect(engOnly.first.languageCode, 'eng');

      final allLangs = await svc.search('SWAT Exiles S01E03', language: 'All');
      expect(allLangs, hasLength(2));

      final tvmazeFallback = await svc.search('Dark S01E01', language: 'English');
      expect(tvmazeFallback, hasLength(1));
      expect(tvmazeFallback.first.title, 'Dark.S01E01.srt');
    });

    test('downloadAndParse supports plain, .gz, and .zip SRTs while rejecting HTML CAPTCHA', () async {
      const sampleSrt = '1\n00:00:01,000 --> 00:00:03,000\nHello world\n';
      final gzBytes = GZipEncoder().encode(utf8.encode(sampleSrt));
      final zipArchive = Archive()
        ..addFile(ArchiveFile('subtitle.srt', sampleSrt.length, utf8.encode(sampleSrt)));
      final zipBytes = ZipEncoder().encode(zipArchive);

      final svc = OnlineSubtitleService(
        client: MockClient((req) async {
          switch (req.url.path) {
            case '/plain.srt':
              return http.Response(sampleSrt, 200);
            case '/sub.gz':
              return http.Response.bytes(gzBytes, 200);
            case '/sub.zip':
              return http.Response.bytes(zipBytes, 200);
            case '/captcha':
              return http.Response(
                '<!DOCTYPE html><html><body>Verify you are human</body></html>',
                200,
                headers: {'content-type': 'text/html; charset=UTF-8'},
              );
            default:
              return http.Response('Not found', 404);
          }
        }),
      );
      addTearDown(svc.close);

      // Verify decodeSubtitleBytes handles .zip directly.
      expect(decodeSubtitleBytes(zipBytes), sampleSrt);

      final plain = await svc.downloadAndParse('https://subs.example.org/plain.srt');
      expect(plain.error, isNull);
      expect(plain.cues, hasLength(1));
      expect(plain.cues.first.text, 'Hello world');

      final gz = await svc.downloadAndParse('https://subs.example.org/sub.gz');
      expect(gz.error, isNull);
      expect(gz.cues, hasLength(1));

      final zip = await svc.downloadAndParse('https://subs.example.org/sub.zip');
      expect(zip.error, isNull);
      expect(zip.cues, hasLength(1));

      final html = await svc.downloadAndParse('https://subs.example.org/captcha');
      expect(html.cues, isEmpty);
      expect(html.error, contains('HTML page'));
    });

    test('search resolves latest episode via rest.opensubtitles.org and maps directly to subs5.strem.io UTF-8 SRT', () async {
      final svc = OnlineSubtitleService(
        client: MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('v3.sg.media-imdb.com/suggestion/x/tracker.json')) {
            return http.Response(
              jsonEncode({
                'd': [
                  {'id': 'tt13875494', 'l': 'Tracker', 'qid': 'tvSeries', 'y': 2024},
                  {'id': 'tt1414378', 'l': 'Tracker', 'qid': 'movie', 'y': 2010},
                ],
              }),
              200,
            );
          }
          if (url.contains('rest.opensubtitles.org/search/episode-8/imdbid-13875494/season-4/sublanguageid-eng')) {
            expect(req.headers['User-Agent'], 'Makaw/1.0');
            return http.Response(
              jsonEncode([
                {
                  'IDSubtitleFile': '1962775821',
                  'SubFileName': 'Tracker.2024.S04E08.WEB (SDH).srt',
                  'SubLanguageID': 'eng',
                  'LanguageName': 'English',
                  'SubDownloadsCnt': '5000',
                  'SubHearingImpaired': '1',
                },
                {
                  'IDSubtitleFile': '1962779054',
                  'SubFileName': 'Tracker.2024.S04E08.1080p.WEB.h264-ETHEL.srt',
                  'SubLanguageID': 'eng',
                  'LanguageName': 'English',
                  'SubDownloadsCnt': '1412',
                  'SubHearingImpaired': '0',
                },
              ]),
              200,
            );
          }
          // Simulate Stremio catalog lag returning empty for S04E08.
          if (url.contains('opensubtitles-v3.strem.io')) {
            return http.Response(jsonEncode({'subtitles': []}), 200);
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(svc.close);

      final hits = await svc.search('Tracker - S04E08 HD (ReleaseMirror.Com) otv-5fgvd.mp4');
      expect(hits, hasLength(2));
      // Non-SDH ranked first ahead of higher-download SDH track.
      expect(hits.first.id, '1962779054');
      expect(hits.first.downloads, 1412);
      expect(
        hits.first.downloadUrl,
        'https://subs5.strem.io/en/download/subencoding-stremio-utf8/src-api/file/1962779054',
      );
      expect(hits[1].hearingImpaired, isTrue);
    });

    test('video_player_page wires OnlineSubtitleService and removes legacy broken CAPTCHA endpoints', () {
      final videoPage =
          File('lib/features/media/presentation/pages/video_player_page.dart')
              .readAsStringSync();
      expect(videoPage, contains('OnlineSubtitleService'));
      expect(videoPage, isNot(contains('dl.opensubtitles.org')));
      expect(videoPage, isNot(contains('yifysubtitles.org')));
    });
  });
}
