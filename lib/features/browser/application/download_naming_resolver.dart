import 'dart:convert';
import 'dart:typed_data';

import '../../../../core/utils/media_filename_heuristics.dart';
import '../data/services/download_transfer.dart';

/// Resolved physical filename and clean UI display title produced by [DownloadNamingResolver].
class DownloadNamingResult {
  final String filename;
  final String displayTitle;
  final String? detectedSignatureExt;

  const DownloadNamingResult({
    required this.filename,
    required this.displayTitle,
    this.detectedSignatureExt,
  });
}

/// Pure-Dart `DN1` download filename and title resolver.
///
/// Resolves one safe, collision-ready physical filename (capped at <= 180 UTF-8
/// bytes) and a separate display title from transfer context, post-redirect URL,
/// `Content-Disposition`, `Content-Type`, and leading file signature bytes.
class DownloadNamingResolver {
  DownloadNamingResolver._();

  static const int maxFilenameUtf8Bytes = 180;

  static const Set<String> _zipContainerExts = {
    '.zip',
    '.apk',
    '.epub',
    '.docx',
    '.xlsx',
    '.pptx',
    '.odt',
    '.ods',
    '.odp',
    '.jar',
  };

  static const Set<String> _ftypExts = {
    '.mp4',
    '.m4v',
    '.m4a',
    '.mov',
    '.3gp',
  };

  static const Set<String> _ebmlExts = {
    '.mkv',
    '.webm',
  };

  static const Set<String> _scriptOrPageExts = {
    '.php',
    '.asp',
    '.aspx',
    '.jsp',
    '.cgi',
    '.html',
    '.htm',
    '.xhtml',
  };

  static const Map<String, String> _typedDefaultStems = {
    '.mp4': 'Video',
    '.mkv': 'Video',
    '.webm': 'Video',
    '.mov': 'Video',
    '.avi': 'Video',
    '.3gp': 'Video',
    '.ts': 'Video',
    '.m3u8': 'Playlist',
    '.mp3': 'Audio',
    '.m4a': 'Audio',
    '.aac': 'Audio',
    '.flac': 'Audio',
    '.wav': 'Audio',
    '.ogg': 'Audio',
    '.jpg': 'Image',
    '.jpeg': 'Image',
    '.png': 'Image',
    '.gif': 'Image',
    '.webp': 'Image',
    '.pdf': 'Document',
    '.epub': 'Document',
    '.docx': 'Document',
    '.xlsx': 'Document',
    '.pptx': 'Document',
    '.txt': 'Document',
    '.html': 'Page',
  };

  /// Inspects up to the first 64 bytes of a staged payload to identify common
  /// file containers and guard against HTML error / HLS playlist disguises.
  static String? detectSignatureExtension(List<int> headBytes) {
    if (headBytes.isEmpty) return null;
    final sample = headBytes.length > 64 ? headBytes.sublist(0, 64) : headBytes;

    // %PDF-
    if (sample.length >= 5 &&
        sample[0] == 0x25 &&
        sample[1] == 0x50 &&
        sample[2] == 0x44 &&
        sample[3] == 0x46 &&
        sample[4] == 0x2D) {
      return '.pdf';
    }

    // PNG
    if (sample.length >= 8 &&
        sample[0] == 0x89 &&
        sample[1] == 0x50 &&
        sample[2] == 0x4E &&
        sample[3] == 0x47 &&
        sample[4] == 0x0D &&
        sample[5] == 0x0A &&
        sample[6] == 0x1A &&
        sample[7] == 0x0A) {
      return '.png';
    }

    // JPEG
    if (sample.length >= 3 &&
        sample[0] == 0xFF &&
        sample[1] == 0xD8 &&
        sample[2] == 0xFF) {
      return '.jpg';
    }

    // GIF87a / GIF89a
    if (sample.length >= 6 &&
        sample[0] == 0x47 &&
        sample[1] == 0x49 &&
        sample[2] == 0x46 &&
        sample[3] == 0x38 &&
        (sample[4] == 0x37 || sample[4] == 0x39) &&
        sample[5] == 0x61) {
      return '.gif';
    }

    // RIFF....WEBP
    if (sample.length >= 12 &&
        sample[0] == 0x52 &&
        sample[1] == 0x49 &&
        sample[2] == 0x46 &&
        sample[3] == 0x46 &&
        sample[8] == 0x57 &&
        sample[9] == 0x45 &&
        sample[10] == 0x42 &&
        sample[11] == 0x50) {
      return '.webp';
    }

    // ISO Base Media (MP4/MOV/M4A): ....ftyp
    if (sample.length >= 8 &&
        sample[4] == 0x66 &&
        sample[5] == 0x74 &&
        sample[6] == 0x79 &&
        sample[7] == 0x70) {
      return '.mp4';
    }

    // EBML (Matroska / WebM)
    if (sample.length >= 4 &&
        sample[0] == 0x1A &&
        sample[1] == 0x45 &&
        sample[2] == 0xDF &&
        sample[3] == 0xA3) {
      return '.mkv';
    }

    // FLAC
    if (sample.length >= 4 &&
        sample[0] == 0x66 &&
        sample[1] == 0x4C &&
        sample[2] == 0x61 &&
        sample[3] == 0x43) {
      return '.flac';
    }

    // OggS
    if (sample.length >= 4 &&
        sample[0] == 0x4F &&
        sample[1] == 0x67 &&
        sample[2] == 0x67 &&
        sample[3] == 0x53) {
      return '.ogg';
    }

    // ZIP local header PK\x03\x04
    if (sample.length >= 4 &&
        sample[0] == 0x50 &&
        sample[1] == 0x4B &&
        sample[2] == 0x03 &&
        sample[3] == 0x04) {
      return '.zip';
    }

    // GZIP \x1F\x8B
    if (sample.length >= 2 && sample[0] == 0x1F && sample[1] == 0x8B) {
      return '.gz';
    }

    // Text-leading checks (strip UTF-8 BOM & leading ASCII whitespace)
    var textStart = 0;
    if (sample.length >= 3 &&
        sample[0] == 0xEF &&
        sample[1] == 0xBB &&
        sample[2] == 0xBF) {
      textStart = 3;
    }
    while (textStart < sample.length &&
        (sample[textStart] == 0x20 ||
            sample[textStart] == 0x09 ||
            sample[textStart] == 0x0A ||
            sample[textStart] == 0x0D)) {
      textStart++;
    }
    if (textStart < sample.length) {
      final leading = latin1
          .decode(Uint8List.sublistView(Uint8List.fromList(sample), textStart))
          .toLowerCase();
      if (leading.startsWith('#extm3u')) {
        return '.m3u8';
      }
      if (leading.startsWith('<!doctype html') ||
          leading.startsWith('<html')) {
        return '.html';
      }
    }

    // MP3 ID3 tag or frame sync (after ruling out UTF BOM / text)
    if (sample.length >= 3 &&
        sample[0] == 0x49 &&
        sample[1] == 0x44 &&
        sample[2] == 0x33) {
      return '.mp3';
    }
    if (sample.length >= 4 &&
        sample[0] == 0xFF &&
        (sample[1] & 0xE0) == 0xE0 &&
        (sample[1] & 0x06) != 0x00) {
      return '.mp3';
    }

    return null;
  }

  /// Truncates the filename stem on Unicode code-point boundaries so the total
  /// encoded leaf (stem + extension) never exceeds [maxBytes] UTF-8 bytes.
  static String boundUtf8Filename(
    String filename, {
    int maxBytes = maxFilenameUtf8Bytes,
  }) {
    final trimmed = filename.trim();
    if (trimmed.isEmpty) return 'download.bin';
    if (utf8.encode(trimmed).length <= maxBytes) return trimmed;

    final ext = _extractExt(trimmed) ?? '';
    final stem = ext.isNotEmpty
        ? trimmed.substring(0, trimmed.length - ext.length)
        : trimmed;
    final extBytes = utf8.encode(ext).length;
    final budget = maxBytes - extBytes;
    if (budget <= 4) {
      final fallback = 'download$ext';
      return utf8.encode(fallback).length <= maxBytes
          ? fallback
          : 'download.bin';
    }

    final buf = StringBuffer();
    var used = 0;
    for (final rune in stem.runes) {
      final ch = String.fromCharCode(rune);
      final bytes = utf8.encode(ch).length;
      if (used + bytes > budget) break;
      buf.write(ch);
      used += bytes;
    }
    final cleanStem = buf.toString().replaceAll(RegExp(r'[.\s_-]+$'), '').trim();
    final safeStem = cleanStem.isEmpty ? 'download' : cleanStem;
    return '$safeStem$ext';
  }

  /// Resolves physical filename & human-readable display title from download
  /// metadata and optional final response headers / leading bytes.
  static DownloadNamingResult resolve({
    required String url,
    String? finalUrl,
    String? suggestedFilename,
    String? explicitUserName,
    String? variantLabel,
    String? contentDisposition,
    String? contentType,
    List<int>? headBytes,
    String? linkText,
    String? pageTitle,
    String? pageUrl,
    String? originPageTitle,
    String? originPageUrl,
    bool isBatch = false,
  }) {
    final sigExt = headBytes != null ? detectSignatureExtension(headBytes) : null;
    final explicitClean = _cleanHint(explicitUserName);
    final cdName =
        MediaFilenameHeuristics.parseContentDispositionFilename(contentDisposition);
    final suggestedClean = _cleanHint(suggestedFilename);
    final finalLeaf = finalUrl != null && finalUrl.trim().isNotEmpty
        ? _cleanHint(_extractLeaf(finalUrl))
        : '';
    final urlLeaf = _cleanHint(_extractLeaf(url));

    final verifiedExt = _resolveVerifiedExtension(
      url: finalUrl?.isNotEmpty == true ? finalUrl! : url,
      originalUrl: url,
      explicitUserName: explicitClean,
      cdName: cdName,
      suggestedName: suggestedClean,
      finalLeaf: finalLeaf,
      urlLeaf: urlLeaf,
      contentType: contentType,
      sigExt: sigExt,
    );

    final chosen = _pickStem(
      url: url,
      finalUrl: finalUrl,
      explicitUserName: explicitClean,
      cdName: cdName,
      suggestedClean: suggestedClean,
      finalLeaf: finalLeaf,
      urlLeaf: urlLeaf,
      linkText: linkText,
      pageTitle: pageTitle,
      pageUrl: pageUrl,
      originPageTitle: originPageTitle,
      originPageUrl: originPageUrl,
      verifiedExt: verifiedExt,
      isBatch: isBatch,
    );

    // Strip only the verified extension here: tiers already removed their
    // own extension, and a blanket strip would eat the last dotted segment
    // of period-separated names (e.g. "...1080p.WEBRip" or "...nkiri.com"),
    // whittling "How.to.Rob.a.Bank..." down toward "How" over re-resolves.
    var stem = _stripVerifiedExtension(chosen.stem, verifiedExt);
    // Sites use periods as word separators (How.to.Rob.a.Bank.2026...):
    // render the full name readably with spaces instead of periods.
    stem = _dotsToSpaces(stem);
    // Drop an appended site name in any form ([NKIRI], -NKIRI,
    // "nkiri com", "www nkiri com") and restore missing apostrophes
    // in contractions (Dont -> Don't, Im -> I'm, Id -> I'd).
    stem = MediaFilenameHeuristics.stripAppendedSiteName(stem);
    stem = MediaFilenameHeuristics.restoreContractions(stem);
    stem = MediaFilenameHeuristics.sanitizeDownloadFilename(stem);
    if (stem.isEmpty) {
      stem = _typedDefaultStems[verifiedExt] ?? 'download';
    }

    final cleanVariant = _cleanVariantLabel(variantLabel);
    if (cleanVariant != null &&
        !stem.toLowerCase().contains(cleanVariant.toLowerCase())) {
      stem = '$stem ($cleanVariant)';
    }

    var safeFilename =
        MediaFilenameHeuristics.sanitizeDownloadFilename('$stem$verifiedExt');
    safeFilename = boundUtf8Filename(safeFilename);
    if (!DownloadTransfer.validFilename(safeFilename)) {
      safeFilename = 'download$verifiedExt';
    }

    final displaySource = chosen.displayHint?.isNotEmpty == true
        ? MediaFilenameHeuristics.restoreContractions(
            MediaFilenameHeuristics.stripAppendedSiteName(
              _dotsToSpaces(chosen.displayHint!),
            ),
          )
        : MediaFilenameHeuristics.stripExtension(safeFilename);

    return DownloadNamingResult(
      filename: safeFilename,
      displayTitle: displaySource,
      detectedSignatureExt: sigExt,
    );
  }

  static ({String stem, String? displayHint}) _pickStem({
    required String url,
    required String? finalUrl,
    required String explicitUserName,
    required String? cdName,
    required String suggestedClean,
    required String finalLeaf,
    required String urlLeaf,
    required String? linkText,
    required String? pageTitle,
    required String? pageUrl,
    required String? originPageTitle,
    required String? originPageUrl,
    required String verifiedExt,
    required bool isBatch,
  }) {
    // 1. User's explicit filename / Sniffer rename always takes priority.
    if (explicitUserName.isNotEmpty) {
      final stem = MediaFilenameHeuristics.stripExtension(explicitUserName);
      if (stem.isNotEmpty) {
        return (stem: stem, displayHint: stem);
      }
    }

    // 2+3. Server/suggested/URL names in priority order — but a truncated
    // first-segment name ("Above.mkv" from a header or WebView hint) must
    // not win over a fuller dotted candidate ("Above.and.beyond.mkv"):
    // period-separated release names are routinely cut at the first dot by
    // intermediaries, so prefer the longest non-opaque candidate whose
    // stem extends an earlier (higher-priority) candidate's stem.
    final finalQuery =
        finalUrl != null ? _extractQueryFilename(finalUrl) : null;
    final urlQuery = _extractQueryFilename(url);
    final orderedCandidates = <String>[
      cdName ?? '',
      suggestedClean,
      finalQuery ?? '',
      finalLeaf,
      urlQuery ?? '',
      urlLeaf,
    ].map(MediaFilenameHeuristics.sanitizeDownloadFilename).toList();
    final meaningful = orderedCandidates
        .where((clean) =>
            clean.isNotEmpty &&
            !MediaFilenameHeuristics.isOpaqueOrGenericFilename(clean) &&
            !MediaFilenameHeuristics.isCaptureOrSocialFilename(clean))
        .toList();
    String normStem(String name) => _dotsToSpaces(
          MediaFilenameHeuristics.stripExtension(name),
        ).toLowerCase();
    for (var i = 0; i < meaningful.length; i++) {
      final clean = meaningful[i];
      final stemNorm = normStem(clean);
      final hasFullerLater = meaningful
          .skip(i + 1)
          .any((later) => normStem(later).startsWith('$stemNorm '));
      if (hasFullerLater) continue;
      final stem = MediaFilenameHeuristics.stripExtension(clean);
      return (stem: stem, displayHint: stem);
    }

    // 4. Per-item link text anchored to that asset.
    if (linkText != null && linkText.trim().isNotEmpty) {
      final cleanLink =
          MediaFilenameHeuristics.cleanPageTitleForFilename(linkText);
      if (cleanLink != null && cleanLink.length >= 3) {
        return (stem: cleanLink, displayHint: cleanLink);
      }
    }

    // 5. Substantive page/origin title ONLY for single downloads (never smudge a
    // generic page title across unrelated batch files).
    if (!isBatch) {
      final fromPage = MediaFilenameHeuristics.cleanPageTitleForFilename(
        pageTitle,
        pageUrl: pageUrl,
      );
      if (fromPage != null) {
        return (stem: fromPage, displayHint: fromPage);
      }
      final fromOrigin = MediaFilenameHeuristics.cleanPageTitleForFilename(
        originPageTitle,
        pageUrl: originPageUrl,
      );
      if (fromOrigin != null) {
        return (stem: fromOrigin, displayHint: fromOrigin);
      }
    }

    // 6. Preserve explicit/URL filename stems unless empty or purely opaque IDs
    // (digits-only, UUID, or hex hash), falling back to typed labels only then.
    for (final raw in [suggestedClean, finalLeaf, urlLeaf]) {
      final stem = MediaFilenameHeuristics.stripExtension(raw);
      if (stem.isEmpty) continue;
      final isPurelyOpaqueId =
          RegExp(r'^[\d_.\-\s]+$').hasMatch(stem) ||
          RegExp(r'^[0-9a-f]{8,}$', caseSensitive: false).hasMatch(stem) ||
          RegExp(r'^[0-9a-f-]{24,}$', caseSensitive: false).hasMatch(stem);
      if (!isPurelyOpaqueId) {
        return (stem: stem, displayHint: stem);
      }
    }

    final fallback = _typedDefaultStems[verifiedExt] ?? 'download';
    return (stem: fallback, displayHint: fallback);
  }

  static String _resolveVerifiedExtension({
    required String url,
    required String originalUrl,
    required String explicitUserName,
    required String? cdName,
    required String suggestedName,
    required String finalLeaf,
    required String urlLeaf,
    required String? contentType,
    required String? sigExt,
  }) {
    final mime = contentType?.split(';').first.trim().toLowerCase() ?? '';

    // Never disguise HTML error responses or HLS manifests under binary extensions.
    if (mime == 'text/html' ||
        mime == 'application/xhtml+xml' ||
        sigExt == '.html') {
      return '.html';
    }
    if (mime == 'application/vnd.apple.mpegurl' ||
        mime == 'application/x-mpegurl' ||
        sigExt == '.m3u8') {
      return '.m3u8';
    }

    String? declaredExt;
    for (final name in [
      cdName,
      explicitUserName,
      suggestedName,
      finalLeaf,
      urlLeaf,
    ]) {
      final ext = _extractExt(name);
      if (ext != null && !_scriptOrPageExts.contains(ext) && ext != '.bin') {
        declaredExt = ext;
        break;
      }
    }

    final mimeExt = MediaFilenameHeuristics.extensionFromMime(contentType);

    if (sigExt != null) {
      if (declaredExt != null) {
        if (sigExt == '.zip' && _zipContainerExts.contains(declaredExt)) {
          return declaredExt;
        }
        if (sigExt == '.mp4' && _ftypExts.contains(declaredExt)) {
          return declaredExt;
        }
        if (sigExt == '.mkv' && _ebmlExts.contains(declaredExt)) {
          return declaredExt;
        }
        if (declaredExt == sigExt) {
          return declaredExt;
        }
      }
      if (mimeExt != null &&
          sigExt == '.zip' &&
          _zipContainerExts.contains(mimeExt)) {
        return mimeExt;
      }
      return sigExt;
    }

    if (mimeExt != null) {
      if (declaredExt != null &&
          declaredExt == mimeExt) {
        return declaredExt;
      }
      if (declaredExt != null &&
          _zipContainerExts.contains(declaredExt) &&
          mimeExt == '.zip') {
        return declaredExt;
      }
      // Prefer declared extension when MIME is generic octet-stream; otherwise use MIME.
      return mimeExt;
    }

    if (declaredExt != null) return declaredExt;

    for (final u in [url, originalUrl]) {
      final uriExt = _extractExt(Uri.tryParse(u)?.path ?? '');
      if (uriExt != null && !_scriptOrPageExts.contains(uriExt)) {
        return uriExt;
      }
    }

    return '.bin';
  }

  static String _stripVerifiedExtension(String stem, String verifiedExt) {
    if (verifiedExt.isNotEmpty &&
        stem.toLowerCase().endsWith(verifiedExt.toLowerCase())) {
      return stem.substring(0, stem.length - verifiedExt.length);
    }
    return stem;
  }

  /// Converts period/underscore word-separators in a stem to spaces:
  /// `How.to.Rob.a.Bank.2026` -> `How to Rob a Bank 2026`, and likewise
  /// `Above_and_beyond_2024` -> `Above and beyond 2024` (sites that use
  /// underscores instead of dots get the same readable rendering).
  /// Slug-style hyphens are handled by [MediaFilenameHeuristics.separatorsToSpaces]
  /// rules (single intra-word hyphens like “Spider-Man” are preserved).
  static String _dotsToSpaces(String stem) {
    if (!stem.contains('.') && !stem.contains('_') && !stem.contains('-')) {
      return stem;
    }
    return MediaFilenameHeuristics.separatorsToSpaces(stem);
  }

  static String? _extractExt(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final leaf = raw.split(RegExp(r'[\\/]')).last;
    final dot = leaf.lastIndexOf('.');
    if (dot <= 0 || dot >= leaf.length - 1) return null;
    final ext = leaf.substring(dot).toLowerCase();
    if (RegExp(r'^\.[a-z0-9]{1,8}$').hasMatch(ext)) {
      return ext;
    }
    return null;
  }

  static String _cleanHint(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';
    try {
      return MediaFilenameHeuristics.sanitizeDownloadFilename(
        Uri.decodeComponent(raw),
      );
    } catch (_) {
      return MediaFilenameHeuristics.sanitizeDownloadFilename(raw);
    }
  }

  static String _extractLeaf(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null) {
      return uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
    }
    return url.split('/').last.split('?').first.split('#').first;
  }

  static String? _extractQueryFilename(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.queryParameters.isEmpty) return null;
    for (final key in ['filename', 'file', 'name', 'title']) {
      final v = uri.queryParameters[key]?.trim();
      if (v != null && v.isNotEmpty) {
        try {
          return Uri.decodeComponent(v);
        } catch (_) {
          return v;
        }
      }
    }
    return null;
  }

  static String? _cleanVariantLabel(String? raw) {
    if (raw == null) return null;
    final clean = MediaFilenameHeuristics.sanitizeDownloadFilename(raw)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (clean.isEmpty || clean.length > 24) return null;
    final lower = clean.toLowerCase();
    if (lower == 'default' || lower == 'unknown' || lower == 'download') {
      return null;
    }
    return clean;
  }
}
