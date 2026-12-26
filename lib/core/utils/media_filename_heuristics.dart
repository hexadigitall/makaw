/// Pure-Dart filename classification, sanitization, and Browser download title
/// resolution shared between Media Library (`ML2-G2`) and Browser Downloads
/// (`DL1-N`). Zero Flutter UI dependencies.
class MediaFilenameHeuristics {
  MediaFilenameHeuristics._();

  static final RegExp _capturePrefixRegex = RegExp(
    r'^(?:vid(?:[_-]|\d|$)|img(?:[_-]|\d|$)|mov(?:[_-]|\d|$)|'
    r'pxl[_-]|dsc[_-]|mvi[_-]|svid[_-]|'
    r'screen[-_ ]?|screenrecord|screenshot|rpreplay|record[_-]|'
    r'whatsapp|ig[_-]|instagram|tiktok|snapchat|fb_vid|'
    r'inshot|capcut|vn\d{6}|youcut|kinemaster|lv_\d|km_\d|trim\.)',
    caseSensitive: false,
  );

  static final RegExp _whatsappMarkerRegex = RegExp(
    r'(?:^|[^a-z0-9])wa\d{4}(?:$|[^a-z0-9])',
    caseSensitive: false,
  );

  static final RegExp _explicitRegex = RegExp(
    r'(?:^xnx\w*|\b(?:xnxx|xvideos|pornhub|xhamster|spankbang|redtube|'
    r'youporn|eporner|hqporner|brazzers|beeg|tube8|tnaflix|xshare|'
    r'xmovies8|sexvid)\b)',
    caseSensitive: false,
  );

  static const Set<String> _genericStems = {
    'download',
    'downloads',
    'video',
    'videos',
    'videoplayback',
    'file',
    'files',
    'index',
    'master',
    'playlist',
    'stream',
    'media',
    'clip',
    'clips',
    'watch',
    'get',
    'play',
    'view',
    'output',
    'untitled',
    'final',
    'export',
    'movie',
    'episode',
    'temp',
    'tmp',
    'document',
    'attachment',
    'share',
    'cdn',
    'blob',
    'asset',
    'raw',
  };

  static const Set<String> _interstitialTitles = {
    'just a moment',
    'attention required',
    'cloudflare',
    'checking your browser',
    'please wait',
    'redirecting',
    'loading',
    'download',
    'downloading',
    'file download',
    'wildshare',
    'sabishare',
    'mega',
    'google',
    'home',
    'error',
    '404',
    '403',
    'not found',
  };

  static final RegExp _yearTokenRegex = RegExp(r'\b(19[5-9]\d|20[0-2]\d)\b');
  static final RegExp _episodeTokenRegex = RegExp(
    r'\b(?:S\d{1,2}[\s._-]*E\d{1,3}|\d{1,2}x\d{1,3}|'
    r'Season[\s._-]*\d{1,2}[\s._-]*(?:Episode|Ep)[\s._-]*\d{1,3})\b',
    caseSensitive: false,
  );
  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );
  static final RegExp _hexHashRegex = RegExp(r'^[0-9a-f]{8,}$', caseSensitive: false);
  static final RegExp _digitsOnlyRegex = RegExp(r'^[\d_.\-\s]+$');
  static final RegExp _trailingDupRegex = RegExp(r'(?:\s*\(\d{1,2}\)|[_-]\d{1,2})$');
  static final RegExp _siteBrandingSuffixRegex = RegExp(
    r'\s*(?:[|\u2013\u2014]\s*[^|\n]+|\s+-\s+(?:naijaprey|netnaija|thenetnaija|'
    r'fzmovies|nkiri|awafim|toxicwap|o2tvseries|sabishare|wildshare|youtube|'
    r'imdb|tmdb|watch\b.*|download\b.*))$',
    caseSensitive: false,
  );
  static final RegExp _downloadVerbPrefixRegex = RegExp(
    r'^(?:download|watch(?:\s+free)?(?:\s+online)?|stream|get)\s*[:\-–]?\s+',
    caseSensitive: false,
  );
  static final RegExp _downloadVerbSuffixRegex = RegExp(
    r'\s*(?:[-|]\s*)?(?:free\s+download|download\s+(?:mp4|mkv|movie|full\s+movie|hd|free)|'
    r'watch\s+(?:free\s+)?online|full\s+movie\s+download)\s*$',
    caseSensitive: false,
  );

  static String stripExtension(String name) {
    final leaf = name.split(RegExp(r'[\\/]')).last;
    final dot = leaf.lastIndexOf('.');
    if (dot <= 0) return leaf;
    final ext = leaf.substring(dot + 1);
    if (ext.length <= 6 && RegExp(r'^[a-zA-Z0-9]+$').hasMatch(ext)) {
      return leaf.substring(0, dot);
    }
    return leaf;
  }

  static bool isCaptureOrSocialFilename(String nameOrStem) {
    final stem = stripExtension(nameOrStem).trim();
    if (stem.isEmpty) return false;
    return _capturePrefixRegex.hasMatch(stem) ||
        _whatsappMarkerRegex.hasMatch(stem);
  }

  static bool isExplicitFilename(String nameOrStem, {String? folder}) {
    final stem = stripExtension(nameOrStem).trim();
    if (stem.isNotEmpty && _explicitRegex.hasMatch(stem)) return true;
    final f = folder?.trim().toLowerCase() ?? '';
    return f == 'private';
  }

  static bool isOpaqueOrGenericFilename(String nameOrStem) {
    var stem = stripExtension(nameOrStem).trim();
    stem = stem.replaceFirst(_trailingDupRegex, '').trim();
    if (stem.isEmpty) return true;

    final lower = stem.toLowerCase();
    if (_genericStems.contains(lower)) return true;
    if (_digitsOnlyRegex.hasMatch(stem)) return true;
    if (_uuidRegex.hasMatch(stem) || _hexHashRegex.hasMatch(stem)) return true;

    // Preserve structured episode / year signals when evaluating surrounding text.
    var stripped = stem
        .replaceAll(_episodeTokenRegex, ' ')
        .replaceAll(_yearTokenRegex, ' ')
        .trim();
    final hasYearOrSeries =
        _yearTokenRegex.hasMatch(stem) || _episodeTokenRegex.hasMatch(stem);
    if (stripped.isEmpty) return !hasYearOrSeries;

    final rawTokens = stripped
        .split(RegExp(r'[^a-zA-Z0-9]+'))
        .where((t) => t.isNotEmpty)
        .toList();
    if (rawTokens.isEmpty) return true;

    final alphaWords = <String>[];
    var mixedAlphaNumCount = 0;
    var digitChars = 0;
    var totalChars = 0;

    for (final tok in rawTokens) {
      totalChars += tok.length;
      final hasDigit = RegExp(r'\d').hasMatch(tok);
      final hasLetter = RegExp(r'[a-zA-Z]').hasMatch(tok);
      for (final ch in tok.codeUnits) {
        if (ch >= 48 && ch <= 57) digitChars++;
      }
      if (hasLetter && !hasDigit) {
        final tl = tok.toLowerCase();
        if (!_genericStems.contains(tl)) {
          alphaWords.add(tok);
        }
      } else if (hasLetter && hasDigit) {
        mixedAlphaNumCount++;
      }
    }

    // No pure alphabetic words (excluding generic words like "file"/"video").
    if (alphaWords.isEmpty) return true;

    final longAlphaWords = alphaWords.where((w) => w.length >= 3).toList();
    if (longAlphaWords.isEmpty) {
      // Allow short real titles like "Up (2009)" or "Us (2019)" only with year/series.
      final shortReal = alphaWords.any((w) => w.length >= 2);
      if (!(shortReal && hasYearOrSeries && mixedAlphaNumCount == 0)) {
        return true;
      }
    }

    // Reject single unbroken random token mixed with digits (e.g. "ab12cd34ef").
    if (rawTokens.length == 1 && rawTokens.first.length >= 9 && mixedAlphaNumCount > 0) {
      return true;
    }

    // Reject single gibberish alpha token with abnormally low vowel ratio when long
    // (e.g. base64-like slugs "xkqmwptzbr").
    if (rawTokens.length == 1 && alphaWords.length == 1) {
      final w = alphaWords.first.toLowerCase();
      if (w.length >= 8) {
        final vowels = RegExp(r'[aeiouy]').allMatches(w).length;
        if (vowels / w.length < 0.18) return true;
      }
    }

    // Reject filenames dominated by numeric IDs with < 2 real words.
    if (totalChars > 0 && (digitChars / totalChars) >= 0.45 && longAlphaWords.length < 2) {
      return true;
    }

    return false;
  }

  /// Parses `filename*=` (RFC 5987) or `filename=` from a HTTP Content-Disposition header.
  static String? parseContentDispositionFilename(String? header) {
    if (header == null || header.trim().isEmpty) return null;

    final extMatch = RegExp(
      "filename\\*\\s*=\\s*\"?(?:[a-z0-9-]+''\\s*)?([^;\"]+)\"?",
      caseSensitive: false,
    ).firstMatch(header);
    if (extMatch != null) {
      final raw = extMatch.group(1)!.trim();
      final decoded = _safeDecodeUri(raw);
      final cleaned = sanitizeDownloadFilename(decoded);
      if (cleaned.isNotEmpty) return cleaned;
    }

    final plainMatch = RegExp(
      'filename\\s*=\\s*"?([^;"]+)"?',
      caseSensitive: false,
    ).firstMatch(header);
    if (plainMatch != null) {
      final raw = plainMatch.group(1)!.trim();
      final decoded = _safeDecodeUri(raw);
      final cleaned = sanitizeDownloadFilename(decoded);
      if (cleaned.isNotEmpty) return cleaned;
    }
    return null;
  }

  /// Cleans a web page title (or URL slug fallback) into a readable file stem.
  /// Returns null when the title is generic, interstitial, or opaque.
  static String? cleanPageTitleForFilename(String? rawTitle, {String? pageUrl}) {
    String candidate = (rawTitle ?? '').trim();
    if (candidate.isNotEmpty) {
      candidate = candidate
          .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
          .replaceAll(RegExp(r'\s{2,}'), ' ')
          .trim();
      // Strip multi-pass site suffixes and download prefixes.
      for (int i = 0; i < 2; i++) {
        candidate = candidate.replaceFirst(_siteBrandingSuffixRegex, '').trim();
        candidate = candidate.replaceFirst(_downloadVerbPrefixRegex, '').trim();
        candidate = candidate.replaceFirst(_downloadVerbSuffixRegex, '').trim();
      }
      candidate = sanitizeDownloadFilename(stripExtension(candidate));
      final lower = candidate.toLowerCase();
      final isInterstitial = _interstitialTitles.any(
        (t) => lower == t || lower.startsWith('$t '),
      );
      if (candidate.isNotEmpty &&
          !isInterstitial &&
          !isOpaqueOrGenericFilename(candidate) &&
          !isCaptureOrSocialFilename(candidate)) {
        return _capLength(candidate, 110);
      }
    }

    // Fallback to readable URL path slug when page title is missing or site name only.
    if (pageUrl != null && pageUrl.trim().isNotEmpty) {
      final uri = Uri.tryParse(pageUrl);
      if (uri != null) {
        final segments = uri.pathSegments.where((s) => s.trim().isNotEmpty).toList();
        for (int i = segments.length - 1; i >= 0; i--) {
          final seg = _safeDecodeUri(segments[i]);
          var clean = stripExtension(seg)
              .replaceAll(RegExp(r'[-_]+'), ' ')
              .replaceAll(RegExp(r'\s{2,}'), ' ')
              .trim();
          clean = sanitizeDownloadFilename(clean);
          final cl = clean.toLowerCase();
          final genericSlug = {'d', 'dl', 'download', 'file', 'watch', 'movie', 'movies', 'series', 'video', 'videos', 'v', 's', 'share'}.contains(cl);
          if (!genericSlug &&
              clean.length >= 3 &&
              !isOpaqueOrGenericFilename(clean) &&
              !isCaptureOrSocialFilename(clean)) {
            return _capLength(_toReadableTitle(clean), 110);
          }
        }
      }
    }
    return null;
  }

  /// Resolves a meaningful download filename using a 5-tier context waterfall:
  /// Content-Disposition -> non-opaque URL/suggested name -> link text ->
  /// page title / origin page title -> original leaf fallback.
  static String resolveSmartDownloadFilename({
    required String url,
    String? suggestedFilename,
    String? contentDisposition,
    String? linkText,
    String? pageTitle,
    String? pageUrl,
    String? originPageTitle,
    String? originPageUrl,
    String? contentType,
  }) {
    final cdName = parseContentDispositionFilename(contentDisposition);
    final rawLeaf = _extractLeafFromUrl(url);
    final suggestedClean = suggestedFilename != null && suggestedFilename.trim().isNotEmpty
        ? sanitizeDownloadFilename(_safeDecodeUri(suggestedFilename))
        : '';

    final bestExt = _pickBestExtension(
      url: url,
      cdName: cdName,
      suggestedName: suggestedClean,
      contentType: contentType,
    );

    // 1. Server Content-Disposition if meaningful
    if (cdName != null &&
        !isOpaqueOrGenericFilename(cdName) &&
        !isCaptureOrSocialFilename(cdName)) {
      return _ensureExt(cdName, bestExt);
    }

    // 2. Suggested filename or URL query/path filename if meaningful.
    // A truncated first dotted segment ("Above") must not shadow the
    // fuller dotted leaf ("Above.and.beyond.mkv").
    final queryName = _extractFilenameFromQuery(url);
    final tier2 = [suggestedClean, queryName ?? '', rawLeaf]
        .map(sanitizeDownloadFilename)
        .where((c) =>
            c.isNotEmpty &&
            !isOpaqueOrGenericFilename(c) &&
            !isCaptureOrSocialFilename(c))
        .toList();
    String normStem(String name) =>
        stripExtension(name).replaceAll('.', ' ').toLowerCase();
    for (var i = 0; i < tier2.length; i++) {
      final stemNorm = normStem(tier2[i]);
      final hasFullerLater =
          tier2.skip(i + 1).any((l) => normStem(l).startsWith('$stemNorm '));
      if (!hasFullerLater) {
        return _ensureExt(tier2[i], bestExt);
      }
    }

    // 3. Clicked anchor text / attribute
    if (linkText != null && linkText.trim().isNotEmpty) {
      final cleanLink = cleanPageTitleForFilename(linkText);
      if (cleanLink != null && cleanLink.length >= 3) {
        return _ensureExt(cleanLink, bestExt);
      }
    }

    // 4. Current page title -> pre-redirect origin page title/slug
    final fromCurrentPage = cleanPageTitleForFilename(pageTitle, pageUrl: pageUrl);
    if (fromCurrentPage != null) {
      return _ensureExt(fromCurrentPage, bestExt);
    }

    final fromOriginPage = cleanPageTitleForFilename(
      originPageTitle,
      pageUrl: originPageUrl,
    );
    if (fromOriginPage != null) {
      return _ensureExt(fromOriginPage, bestExt);
    }

    // 5. Fallback to whatever direct name was provided
    final fallback = sanitizeDownloadFilename(
      suggestedClean.isNotEmpty ? suggestedClean : rawLeaf,
    );
    final safeBase = fallback.isEmpty ? 'download' : fallback;
    return _ensureExt(safeBase, bestExt);
  }

  static String sanitizeDownloadFilename(String raw) {
    var s = raw.split(RegExp(r'[\\/]')).last;
    s = s.replaceAll(RegExp(r'[\x00-\x1f<>:"/\\|?*]'), ' ');
    s = s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    s = s.replaceAll(RegExp(r'[.\s]+$'), '');
    if (RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)', caseSensitive: false).hasMatch(s)) {
      s = 'file_$s';
    }
    return s;
  }

  static String? extensionFromMime(String? contentType) {
    if (contentType == null || contentType.trim().isEmpty) return null;
    final mime = contentType.split(';').first.trim().toLowerCase();
    const map = {
      'video/mp4': '.mp4',
      'video/x-matroska': '.mkv',
      'video/mkv': '.mkv',
      'video/webm': '.webm',
      'video/quicktime': '.mov',
      'video/x-msvideo': '.avi',
      'video/3gpp': '.3gp',
      'video/mp2t': '.ts',
      'audio/mpeg': '.mp3',
      'audio/mp4': '.m4a',
      'audio/aac': '.aac',
      'audio/flac': '.flac',
      'audio/wav': '.wav',
      'audio/ogg': '.ogg',
      'image/jpeg': '.jpg',
      'image/png': '.png',
      'image/gif': '.gif',
      'image/webp': '.webp',
      'application/pdf': '.pdf',
      'application/zip': '.zip',
      'application/x-rar-compressed': '.rar',
      'application/vnd.rar': '.rar',
      'application/x-7z-compressed': '.7z',
      'application/epub+zip': '.epub',
    };
    return map[mime];
  }

  static String _safeDecodeUri(String raw) {
    try {
      return Uri.decodeComponent(raw);
    } catch (_) {
      return raw;
    }
  }

  static String _extractLeafFromUrl(String url) {
    final uri = Uri.tryParse(url);
    final raw = uri != null
        ? (uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '')
        : url.split('/').last.split('?').first.split('#').first;
    return _safeDecodeUri(raw);
  }

  static String? _extractFilenameFromQuery(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.queryParameters.isEmpty) return null;
    for (final key in ['filename', 'file', 'name', 'title']) {
      final v = uri.queryParameters[key];
      if (v != null && v.trim().isNotEmpty) {
        return _safeDecodeUri(v.trim());
      }
    }
    return null;
  }

  static String _pickBestExtension({
    required String url,
    String? cdName,
    String? suggestedName,
    String? contentType,
  }) {
    for (final candidate in [cdName, suggestedName, _extractLeafFromUrl(url)]) {
      if (candidate == null || candidate.isEmpty) continue;
      final dot = candidate.lastIndexOf('.');
      if (dot > 0 && dot < candidate.length - 1) {
        final ext = candidate.substring(dot).toLowerCase();
        if (RegExp(r'^\.[a-z0-9]{2,5}$').hasMatch(ext) && ext != '.php' && ext != '.html' && ext != '.asp' && ext != '.aspx') {
          return ext;
        }
      }
    }
    final fromMime = extensionFromMime(contentType);
    if (fromMime != null) return fromMime;
    final lowerUrl = url.toLowerCase();
    for (final ext in ['.mkv', '.mp4', '.webm', '.mov', '.avi', '.mp3', '.m4a', '.pdf', '.zip', '.epub']) {
      if (lowerUrl.contains(ext)) return ext;
    }
    return '.bin';
  }

  /// Periods are word separators in site-generated media names
  /// (`How.to.Rob.a.Bank.2026...`): render them as spaces, stem only.
  static String dotsToSpaces(String stem) {
    if (!stem.contains('.')) return stem;
    return stem
        .split('.')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .join(' ');
  }

  static String _ensureExt(String name, String ext) {
    final dot = name.lastIndexOf('.');
    if (dot > 0 && dot < name.length - 1) {
      final currentExt = name.substring(dot).toLowerCase();
      if (RegExp(r'^\.[a-z0-9]{2,5}$').hasMatch(currentExt)) {
        final stem = dotsToSpaces(name.substring(0, dot));
        if (currentExt == '.bin' && ext != '.bin') {
          return '$stem$ext';
        }
        return '$stem$currentExt';
      }
    }
    return '${dotsToSpaces(name)}$ext';
  }

  static String _toReadableTitle(String input) {
    if (input != input.toLowerCase()) return input;
    return input
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1))
        .join(' ');
  }

  static String _capLength(String value, int maxLen) {
    if (value.length <= maxLen) return value;
    return value.substring(0, maxLen).trim();
  }
}
