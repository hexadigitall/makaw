import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../../core/platform/file_exclusion_filter.dart';
import 'media_continuity_handoff.dart';
import 'subtitle_cue_index.dart';

/// Parsed title, episode, and release year extracted from a user search or filename.
class ParsedSubtitleQuery {
  final String cleanTitle;
  final int? season;
  final int? episode;
  final int? year;

  const ParsedSubtitleQuery({
    required this.cleanTitle,
    this.season,
    this.episode,
    this.year,
  });

  bool get isEpisode => season != null && episode != null;
}

/// Downloadable subtitle candidate returned by [OnlineSubtitleService.search].
class OnlineSubtitleCandidate {
  final String id;
  final String title;
  final String languageCode;
  final String languageLabel;
  final String downloadUrl;
  final String source;
  final String format;
  final String? encoding;
  final int downloads;
  final bool hearingImpaired;

  const OnlineSubtitleCandidate({
    required this.id,
    required this.title,
    required this.languageCode,
    required this.languageLabel,
    required this.downloadUrl,
    required this.source,
    this.format = 'srt',
    this.encoding,
    this.downloads = 0,
    this.hearingImpaired = false,
  });
}

/// Captcha-free online subtitle search and download service.
///
/// Combines real-time episode/movie indexing (`rest.opensubtitles.org` with
/// honest `Makaw/1.0` headers), IMDb Suggest + TVMaze series ID resolution,
/// and direct UTF-8 `.srt` delivery via `subs5.strem.io` (with Stremio catalog
/// fallback), while strictly blocking Private/Incognito/credential names locally.
class OnlineSubtitleService {
  static const Duration requestTimeout = Duration(seconds: 10);
  static const Duration downloadTimeout = Duration(seconds: 15);
  static const Map<String, String> _restHeaders = {
    'User-Agent': 'Makaw/1.0',
    'X-User-Agent': 'Makaw/1.0',
  };

  static const Map<String, Set<String>> _languageMap = {
    'english': {'eng', 'en'},
    'arabic': {'ara', 'ar'},
    'bengali': {'ben', 'bn'},
    'chinese': {'chi', 'zho', 'zh', 'zht', 'zhe'},
    'dutch': {'dut', 'nld', 'nl'},
    'french': {'fre', 'fra', 'fr'},
    'german': {'ger', 'deu', 'de'},
    'greek': {'ell', 'gre', 'el'},
    'hebrew': {'heb', 'he'},
    'hindi': {'hin', 'hi'},
    'indonesian': {'ind', 'id'},
    'italian': {'ita', 'it'},
    'japanese': {'jpn', 'ja'},
    'korean': {'kor', 'ko'},
    'persian': {'per', 'fas', 'fa'},
    'polish': {'pol', 'pl'},
    'portuguese': {'por', 'pob', 'pt'},
    'romanian': {'rum', 'ron', 'ro'},
    'russian': {'rus', 'ru'},
    'spanish': {'spa', 'es'},
    'swedish': {'swe', 'sv'},
    'thai': {'tha', 'th'},
    'turkish': {'tur', 'tr'},
    'ukrainian': {'ukr', 'uk'},
    'vietnamese': {'vie', 'vi'},
  };

  static const Map<String, String> _primarySlugMap = {
    'english': 'eng',
    'arabic': 'ara',
    'bengali': 'ben',
    'chinese': 'chi',
    'dutch': 'dut',
    'french': 'fre',
    'german': 'ger',
    'greek': 'ell',
    'hebrew': 'heb',
    'hindi': 'hin',
    'indonesian': 'ind',
    'italian': 'ita',
    'japanese': 'jpn',
    'korean': 'kor',
    'persian': 'per',
    'polish': 'pol',
    'portuguese': 'por',
    'romanian': 'rum',
    'russian': 'rus',
    'spanish': 'spa',
    'swedish': 'swe',
    'thai': 'tha',
    'turkish': 'tur',
    'ukrainian': 'ukr',
    'vietnamese': 'vie',
  };

  static const Map<String, String> _codeToDisplay = {
    'eng': 'English',
    'en': 'English',
    'ara': 'Arabic',
    'ar': 'Arabic',
    'ben': 'Bengali',
    'bn': 'Bengali',
    'chi': 'Chinese',
    'zho': 'Chinese',
    'zh': 'Chinese',
    'dut': 'Dutch',
    'nld': 'Dutch',
    'fre': 'French',
    'fra': 'French',
    'fr': 'French',
    'ger': 'German',
    'deu': 'German',
    'ell': 'Greek',
    'gre': 'Greek',
    'heb': 'Hebrew',
    'hin': 'Hindi',
    'ind': 'Indonesian',
    'ita': 'Italian',
    'jpn': 'Japanese',
    'kor': 'Korean',
    'per': 'Persian',
    'fas': 'Persian',
    'pol': 'Polish',
    'por': 'Portuguese',
    'pob': 'Portuguese (BR)',
    'rum': 'Romanian',
    'ron': 'Romanian',
    'rus': 'Russian',
    'spa': 'Spanish',
    'es': 'Spanish',
    'swe': 'Swedish',
    'tha': 'Thai',
    'tur': 'Turkish',
    'ukr': 'Ukrainian',
    'vie': 'Vietnamese',
  };

  final http.Client _client;

  OnlineSubtitleService({http.Client? client})
      : _client = client ?? http.Client();

  void close() => _client.close();

  static bool isBlockedQuery(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return true;
    if (MediaProgressMerger.isPrivateOrExcludedKey(trimmed)) return true;
    if (RegExp(r'\bincognito\b', caseSensitive: false).hasMatch(trimmed)) {
      return true;
    }
    for (final token in trimmed.split(RegExp(r'\s+'))) {
      if (FileExclusionFilter.shouldExclude(token)) return true;
    }
    return false;
  }

  static Set<String> languageCodesForName(String langName) {
    final key = langName.trim().toLowerCase();
    if (key.isEmpty || key == 'all') return const {};
    return _languageMap[key] ?? {key};
  }

  static String? primaryRestLanguageSlug(String langName) {
    final key = langName.trim().toLowerCase();
    if (key.isEmpty || key == 'all') return null;
    return _primarySlugMap[key];
  }

  /// Extracts a clean title, optional season/episode, and optional year from
  /// a raw video filename or search query.
  static ParsedSubtitleQuery parseQuery(String raw) {
    var working = raw.trim();
    if (working.isEmpty) {
      return const ParsedSubtitleQuery(cleanTitle: '');
    }

    working = working.replaceFirst(
      RegExp(r'\.(mp4|mkv|avi|mov|webm|m4v|ts|flv|wmv)$', caseSensitive: false),
      '',
    );

    int? season;
    int? episode;
    int? epStart;

    final seMatch = RegExp(
      r'(?:^|[\s.\-_(\[])S(\d{1,2})\s*E(\d{1,3})(?:$|[\s.\-_)\]])',
      caseSensitive: false,
    ).firstMatch(working);
    final xMatch = seMatch == null
        ? RegExp(
            r'(?:^|[\s.\-_(\[])(\d{1,2})x(\d{1,3})(?:$|[\s.\-_)\]])',
            caseSensitive: false,
          ).firstMatch(working)
        : null;
    final longMatch = (seMatch == null && xMatch == null)
        ? RegExp(
            r'Season\s*(\d{1,2})\s*Episode\s*(\d{1,3})',
            caseSensitive: false,
          ).firstMatch(working)
        : null;
    final epOnlyMatch = (seMatch == null && xMatch == null && longMatch == null)
        ? RegExp(
            r'(?:^|[\s.\-_(\[])Ep?(?:isode)?[\s.\-_]*(\d{1,3})(?:$|[\s.\-_)\]])',
            caseSensitive: false,
          ).firstMatch(working)
        : null;

    if (seMatch != null) {
      season = int.tryParse(seMatch.group(1)!);
      episode = int.tryParse(seMatch.group(2)!);
      epStart = seMatch.start;
    } else if (xMatch != null) {
      season = int.tryParse(xMatch.group(1)!);
      episode = int.tryParse(xMatch.group(2)!);
      epStart = xMatch.start;
    } else if (longMatch != null) {
      season = int.tryParse(longMatch.group(1)!);
      episode = int.tryParse(longMatch.group(2)!);
      epStart = longMatch.start;
    } else if (epOnlyMatch != null) {
      season = 1;
      episode = int.tryParse(epOnlyMatch.group(1)!);
      epStart = epOnlyMatch.start;
    }

    if (epStart != null) {
      final before = working.substring(0, epStart).trim();
      if (before.isNotEmpty) {
        working = before;
      } else {
        final match = seMatch ?? xMatch ?? longMatch ?? epOnlyMatch!;
        working = working.substring(match.end).trim();
      }
    }

    // Remove bracketed distributor/watermark blocks while rescuing 4-digit year.
    int? year;
    working = working.replaceAllMapped(
      RegExp(r'[\[\(]([^\]\)]*)[\]\)]'),
      (m) {
        final inner = (m.group(1) ?? '').trim();
        if (RegExp(r'^(19\d{2}|20\d{2})$').hasMatch(inner)) {
          year ??= int.tryParse(inner);
        }
        return ' ';
      },
    );

    // Strip embedded domain watermarks and release quality/codec tags.
    working = working.replaceAll(
      RegExp(r'\b[a-z0-9-]+\.(com|net|org|tv|me|io|cc|ch|co)\b',
          caseSensitive: false),
      ' ',
    );
    working = working.replaceAll(
      RegExp(
        r'\b(2160p|1080p|720p|480p|360p|4k|x264|x265|h\.?264|h\.?265|hevc|av1|'
        r'web[\s.\-_]?dl|webrip|bluray|brrip|hdrip|hdtv|dvdrip|camrip|'
        r'aac|ac3|ddp?5\.?1|dts|hd)\b',
        caseSensitive: false,
      ),
      ' ',
    );

    final preYear = working;
    if (year == null) {
      final yMatch = RegExp(
        r'(?:^|[\s.\-_])(19\d{2}|20\d{2})(?:$|[\s.\-_])',
      ).firstMatch(working);
      if (yMatch != null) {
        final stripped = working.replaceFirst(yMatch.group(0)!, ' ').trim();
        if (stripped.replaceAll(RegExp(r'[\s.\-_]+'), '').isNotEmpty) {
          year = int.tryParse(yMatch.group(1)!);
          working = stripped;
        }
      }
    }
    if (working.trim().isEmpty) working = preYear;

    final cleanTitle = working
        .replaceAll(RegExp(r'[._\-]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    return ParsedSubtitleQuery(
      cleanTitle: cleanTitle,
      season: season,
      episode: episode,
      year: year,
    );
  }

  /// Formats a clean default query string for pre-filling the search field.
  static String suggestSearchQuery(String rawFilename) {
    final parsed = parseQuery(rawFilename);
    if (parsed.cleanTitle.isEmpty) return rawFilename.trim();
    if (parsed.isEpisode) {
      final s = parsed.season!.toString().padLeft(2, '0');
      final e = parsed.episode!.toString().padLeft(2, '0');
      return '${parsed.cleanTitle} S${s}E$e';
    }
    if (parsed.year != null) {
      return '${parsed.cleanTitle} ${parsed.year}';
    }
    return parsed.cleanTitle;
  }

  /// True when the response payload is an HTML block/CAPTCHA page rather than text cues.
  static bool isLikelyHtmlPayload(String decodedText, {String? contentType}) {
    final ct = contentType?.toLowerCase() ?? '';
    if (ct.contains('text/html') || ct.contains('application/xhtml')) {
      return true;
    }
    final head = decodedText.trimLeft().toLowerCase();
    return head.startsWith('<!doctype html') ||
        head.startsWith('<html') ||
        head.startsWith('<head');
  }

  Future<List<OnlineSubtitleCandidate>> search(
    String rawQuery, {
    String language = 'English',
  }) async {
    if (isBlockedQuery(rawQuery)) return const [];
    final parsed = parseQuery(rawQuery);
    if (parsed.cleanTitle.isEmpty) return const [];

    final imdbCandidates = await _resolveImdbCandidates(parsed);
    final desiredCodes = languageCodesForName(language);
    final langSlug = primaryRestLanguageSlug(language);
    final queryTokens = parsed.cleanTitle
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 3)
        .toSet();

    // 1. Primary: Real-time structured IMDb lookup on rest.opensubtitles.org -> subs5.strem.io UTF-8 SRT.
    for (final c in imdbCandidates.take(3)) {
      final digits = c.imdbId.replaceFirst(RegExp(r'^tt', caseSensitive: false), '');
      if (digits.isEmpty) continue;
      final restPath = parsed.isEpisode
          ? '/search/episode-${parsed.episode}/imdbid-$digits/season-${parsed.season}${langSlug != null ? '/sublanguageid-$langSlug' : ''}'
          : '/search/imdbid-$digits${langSlug != null ? '/sublanguageid-$langSlug' : ''}';
      final found = await _queryRestOpenSubtitles(
        restPath,
        desiredCodes: desiredCodes,
        queryTokens: queryTokens,
      );
      if (found.isNotEmpty) return found;
    }

    // 2. Fallback: Real-time fulltext query on rest.opensubtitles.org.
    final fulltextQuery = suggestSearchQuery(rawQuery).toLowerCase();
    if (fulltextQuery.isNotEmpty) {
      final fulltextPath =
          '/search/query-${Uri.encodeComponent(fulltextQuery)}${langSlug != null ? '/sublanguageid-$langSlug' : ''}';
      final found = await _queryRestOpenSubtitles(
        fulltextPath,
        desiredCodes: desiredCodes,
        queryTokens: queryTokens,
      );
      if (found.isNotEmpty) return found;
    }

    // 3. Secondary fallback: opensubtitles-v3.strem.io JSON catalog.
    for (final c in imdbCandidates.take(3)) {
      final paths = <String>[
        if (parsed.isEpisode)
          '/subtitles/series/${c.imdbId}:${parsed.season}:${parsed.episode}.json'
        else
          '/subtitles/movie/${c.imdbId}.json',
        if (!parsed.isEpisode && c.isSeries)
          '/subtitles/series/${c.imdbId}:1:1.json',
      ];
      for (final path in paths) {
        final found = await _queryStremioOpenSubtitles(
          path,
          desiredCodes: desiredCodes,
          queryTokens: queryTokens,
        );
        if (found.isNotEmpty) return found;
      }
    }

    return const [];
  }

  Future<({List<SubtitleLine> cues, String rawText, String? error})>
      downloadAndParse(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return (cues: const <SubtitleLine>[], rawText: '', error: 'Invalid subtitle URL');
    }

    try {
      final res = await _client
          .get(uri, headers: const {'User-Agent': 'Makaw/1.0'})
          .timeout(downloadTimeout);
      if (res.statusCode != 200) {
        return (
          cues: const <SubtitleLine>[],
          rawText: '',
          error: 'Subtitle server returned HTTP ${res.statusCode}',
        );
      }
      final ct = res.headers['content-type'];
      final isBinaryArchive = res.bodyBytes.length >= 2 &&
          ((res.bodyBytes[0] == 0x1F && res.bodyBytes[1] == 0x8B) ||
              (res.bodyBytes[0] == 0x50 && res.bodyBytes[1] == 0x4B));
      if (!isBinaryArchive && ct != null && ct.toLowerCase().contains('text/html')) {
        return (
          cues: const <SubtitleLine>[],
          rawText: '',
          error: 'Subtitle host returned an HTML page instead of a subtitle file',
        );
      }

      final raw = decodeSubtitleBytes(res.bodyBytes);
      if (isLikelyHtmlPayload(raw)) {
        return (
          cues: const <SubtitleLine>[],
          rawText: '',
          error: 'Subtitle host returned an HTML page instead of a subtitle file',
        );
      }

      final cues = parseSubtitleContent(raw, filePath: uri.path);
      if (cues.isEmpty) {
        return (
          cues: const <SubtitleLine>[],
          rawText: '',
          error: 'Downloaded file had no readable subtitle cues',
        );
      }
      return (cues: cues, rawText: raw, error: null);
    } catch (_) {
      return (
        cues: const <SubtitleLine>[],
        rawText: '',
        error: 'Could not download subtitle',
      );
    }
  }

  Future<List<({String imdbId, bool isSeries})>> _resolveImdbCandidates(
    ParsedSubtitleQuery parsed,
  ) async {
    if (RegExp(r'^tt\d{5,}$', caseSensitive: false).hasMatch(parsed.cleanTitle)) {
      return [(imdbId: parsed.cleanTitle.toLowerCase(), isSeries: parsed.isEpisode)];
    }

    final exactYearMatches = <({String imdbId, bool isSeries})>[];
    final typeMatches = <({String imdbId, bool isSeries})>[];
    final others = <({String imdbId, bool isSeries})>[];
    final seen = <String>{};

    try {
      final suggestQuery = parsed.cleanTitle.toLowerCase();
      final uri = Uri.https(
        'v3.sg.media-imdb.com',
        '/suggestion/x/${Uri.encodeComponent(suggestQuery)}.json',
      );
      final res = await _client.get(uri).timeout(requestTimeout);
      if (res.statusCode == 200 && res.body.isNotEmpty) {
        final decoded = jsonDecode(res.body);
        final list = decoded is Map ? (decoded['d'] as List? ?? const []) : const [];
        for (final row in list) {
          if (row is! Map) continue;
          final id = row['id']?.toString().trim() ?? '';
          if (!id.startsWith('tt') || !seen.add(id)) continue;
          final qid = (row['qid'] ?? row['q'] ?? '').toString().toLowerCase();
          final isSeries = qid.contains('tvseries') ||
              qid.contains('tvminiseries') ||
              qid.contains('tv series');
          final rowYear = int.tryParse(row['y']?.toString() ?? '');
          final rec = (imdbId: id, isSeries: isSeries);
          if (parsed.isEpisode == isSeries &&
              parsed.year != null &&
              rowYear == parsed.year) {
            exactYearMatches.add(rec);
          } else if (parsed.isEpisode == isSeries) {
            typeMatches.add(rec);
          } else {
            others.add(rec);
          }
        }
      }
    } catch (_) {}

    if (parsed.isEpisode && exactYearMatches.isEmpty && typeMatches.isEmpty) {
      try {
        final uri = Uri.https(
          'api.tvmaze.com',
          '/singlesearch/shows',
          {'q': parsed.cleanTitle},
        );
        final res = await _client.get(uri).timeout(requestTimeout);
        if (res.statusCode == 200 && res.body.isNotEmpty) {
          final decoded = jsonDecode(res.body);
          final externals = decoded is Map ? decoded['externals'] : null;
          final imdb = externals is Map ? externals['imdb']?.toString().trim() : null;
          if (imdb != null && imdb.startsWith('tt') && seen.add(imdb)) {
            typeMatches.add((imdbId: imdb, isSeries: true));
          }
        }
      } catch (_) {}
    }

    return [...exactYearMatches, ...typeMatches, ...others];
  }

  Future<List<OnlineSubtitleCandidate>> _queryRestOpenSubtitles(
    String path, {
    required Set<String> desiredCodes,
    required Set<String> queryTokens,
  }) async {
    try {
      final uri = Uri.parse('https://rest.opensubtitles.org$path');
      final res = await _client
          .get(uri, headers: _restHeaders)
          .timeout(requestTimeout);
      if (res.statusCode != 200 || res.body.trim().isEmpty) return const [];
      final decoded = jsonDecode(res.body);
      if (decoded is! List) return const [];

      final seenUrls = <String>{};
      final out = <OnlineSubtitleCandidate>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final fileId = item['IDSubtitleFile']?.toString().trim() ?? '';
        if (!RegExp(r'^\d+$').hasMatch(fileId)) continue;

        final langCode =
            (item['SubLanguageID'] ?? '').toString().trim().toLowerCase();
        if (desiredCodes.isNotEmpty && !desiredCodes.contains(langCode)) {
          continue;
        }

        final url =
            'https://subs5.strem.io/en/download/subencoding-stremio-utf8/src-api/file/$fileId';
        if (!seenUrls.add(url)) continue;

        final fileName = item['SubFileName']?.toString().trim() ?? '';
        final releaseName = item['MovieReleaseName']?.toString().trim() ?? '';
        final title = fileName.isNotEmpty
            ? fileName
            : (releaseName.isNotEmpty ? releaseName : 'Subtitle #$fileId');
        final downloads =
            int.tryParse(item['SubDownloadsCnt']?.toString() ?? '0') ?? 0;
        final sdh = item['SubHearingImpaired']?.toString() == '1';
        final fmt = item['SubFormat']?.toString().trim().toLowerCase();

        out.add(
          OnlineSubtitleCandidate(
            id: fileId,
            title: title,
            languageCode: langCode.isEmpty ? 'und' : langCode,
            languageLabel: item['LanguageName']?.toString().trim().isNotEmpty == true
                ? item['LanguageName'].toString().trim()
                : (_codeToDisplay[langCode] ?? langCode.toUpperCase()),
            downloadUrl: url,
            source: 'OpenSubtitles',
            format: (fmt != null && fmt.isNotEmpty) ? fmt : 'srt',
            encoding: item['SubEncoding']?.toString(),
            downloads: downloads,
            hearingImpaired: sdh,
          ),
        );
      }

      out.sort((a, b) {
        if (a.hearingImpaired != b.hearingImpaired) {
          return a.hearingImpaired ? 1 : -1;
        }
        final aHits = queryTokens.where((t) => a.title.toLowerCase().contains(t)).length;
        final bHits = queryTokens.where((t) => b.title.toLowerCase().contains(t)).length;
        if (aHits != bHits) return bHits.compareTo(aHits);
        return b.downloads.compareTo(a.downloads);
      });
      return out.take(30).toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<List<OnlineSubtitleCandidate>> _queryStremioOpenSubtitles(
    String path, {
    required Set<String> desiredCodes,
    required Set<String> queryTokens,
  }) async {
    try {
      final uri = Uri.https('opensubtitles-v3.strem.io', path);
      final res = await _client.get(uri).timeout(requestTimeout);
      if (res.statusCode != 200 || res.body.trim().isEmpty) return const [];
      final decoded = jsonDecode(res.body);
      final rawList =
          decoded is Map ? (decoded['subtitles'] as List? ?? const []) : const [];

      final seenUrls = <String>{};
      final out = <OnlineSubtitleCandidate>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final url = item['url']?.toString().trim() ?? '';
        final uriParsed = Uri.tryParse(url);
        if (uriParsed == null ||
            (uriParsed.scheme != 'http' && uriParsed.scheme != 'https')) {
          continue;
        }
        if (!seenUrls.add(url)) continue;

        final langCode = (item['lang'] ?? '').toString().trim().toLowerCase();
        if (desiredCodes.isNotEmpty && !desiredCodes.contains(langCode)) {
          continue;
        }

        final fileName = item['subtitleFileName']?.toString().trim() ?? '';
        final releaseName = item['movieReleaseName']?.toString().trim() ?? '';
        final title = fileName.isNotEmpty
            ? fileName
            : (releaseName.isNotEmpty
                ? releaseName
                : 'Subtitle #${item['id'] ?? out.length + 1}');
        final extMatch = RegExp(r'\.(srt|vtt|ass|ssa|sub)$', caseSensitive: false)
            .firstMatch(fileName);
        out.add(
          OnlineSubtitleCandidate(
            id: item['id']?.toString() ?? url,
            title: title,
            languageCode: langCode.isEmpty ? 'und' : langCode,
            languageLabel: _codeToDisplay[langCode] ??
                (langCode.isEmpty ? 'Unknown' : langCode.toUpperCase()),
            downloadUrl: url,
            source: 'OpenSubtitles v3',
            format: extMatch?.group(1)?.toLowerCase() ?? 'srt',
            encoding: item['SubEncoding']?.toString(),
          ),
        );
      }

      out.sort((a, b) {
        final aUtf8 = (a.encoding ?? '').toUpperCase().contains('UTF') ? 1 : 0;
        final bUtf8 = (b.encoding ?? '').toUpperCase().contains('UTF') ? 1 : 0;
        if (aUtf8 != bUtf8) return bUtf8.compareTo(aUtf8);
        final aHits = queryTokens.where((t) => a.title.toLowerCase().contains(t)).length;
        final bHits = queryTokens.where((t) => b.title.toLowerCase().contains(t)).length;
        return bHits.compareTo(aHits);
      });

      return out.take(30).toList(growable: false);
    } catch (_) {
      return const [];
    }
  }
}
