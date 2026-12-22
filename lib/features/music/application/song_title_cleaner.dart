/// Normalizes song titles/artists coming from streaming catalogs (YouTube
/// video titles, channel names) so they display cleanly and can be matched
/// by the lyrics lookup and download de-duplication.
class SongTitleCleaner {
  SongTitleCleaner._();

  static const String _noiseKeywords =
      r'(official\s+(?:music\s+)?video|official\s+audio|official|music\s+video|lyric\s+video|lyrics?|visualizer|audio|video|hd|hq|4k|8k|1080p|720p|mv|m/v|full\s+video|explicit|clean\s+version|color\s+coded|closed\s+captions?|with\s+lyrics)';

  static final RegExp _bracketNoise = RegExp(
    r'[\(\[\{][^\)\]\}]*\b' + _noiseKeywords + r'\b[^\)\]\}]*[\)\]\}]',
    caseSensitive: false,
  );

  static final RegExp _dashNoise = RegExp(
    r'\s*[-\u2013\u2014|]\s*[^-\u2013\u2014|]*\b' + _noiseKeywords + r'\b.*$',
    caseSensitive: false,
  );

  static final RegExp _trailingNoise = RegExp(
    r'\s*\b' + _noiseKeywords + r'\b\s*$',
    caseSensitive: false,
  );

  static final RegExp _featBracket = RegExp(
    r'[\(\[]\s*(feat\.?|ft\.?|featuring)\b[^\)\]]*[\)\]]',
    caseSensitive: false,
  );

  static final RegExp _featTail = RegExp(
    r'\s+\b(feat\.?|ft\.?|featuring)\b.*$',
    caseSensitive: false,
  );

  static final RegExp _allBrackets = RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]');

  static String _collapse(String value) =>
      value.replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _stripNoise(String raw) {
    var t = raw.trim();
    if (t.isEmpty) return t;
    var previous = '';
    var guard = 0;
    while (t != previous && guard++ < 4) {
      previous = t;
      t = t.replaceAll(_bracketNoise, ' ');
      t = t.replaceAll(_dashNoise, ' ');
      t = t.replaceAll(_trailingNoise, ' ');
    }
    // Leading/trailing separators and quotes left behind by stripping.
    t = t.replaceAll(RegExp(r'^[\s\-–—|:•·]+'), '');
    t = t.replaceAll(RegExp(r'[\s\-–—|:•·]+$'), '');
    t = t.replaceAll(RegExp(r'''^["“”'‘’]+|["“”'‘’]+$'''), '');
    return _collapse(t);
  }

  static String cleanTitle(String raw) {
    final cleaned = _stripNoise(raw);
    return cleaned.isEmpty ? raw.trim() : cleaned;
  }

  static String cleanArtist(String raw) {
    var t = raw.trim();
    if (t.isEmpty) return t;
    t = t.replaceAll(RegExp(r'\s*-\s*topic\s*$', caseSensitive: false), '');
    t = t.replaceAll(RegExp(r'\s*official\s*$', caseSensitive: false), '');
    // "DrakeVEVO" -> "Drake" (keep short names that merely end in vevo).
    final vevo = RegExp(r'^(.*?)\s*vevo$', caseSensitive: false).firstMatch(t);
    if (vevo != null && vevo.group(1)!.trim().length >= 3) {
      t = vevo.group(1)!;
    }
    t = _stripNoise(t);
    return t.isEmpty ? raw.trim() : t;
  }

  static bool _looksUnknown(String artist) {
    final a = artist.trim().toLowerCase();
    return a.isEmpty ||
        a == 'unknown' ||
        a == 'unknown artist' ||
        a == 'various artists' ||
        a == 'topic';
  }

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  /// Returns cleaned display title/artist. Splits `"Artist - Song"` YouTube
  /// titles when the channel name matches (or is missing), and strips
  /// `(Official Video)` / `[Lyrics]` / `- Topic` noise.
  static ({String title, String artist}) clean({
    required String rawTitle,
    required String rawArtist,
  }) {
    var title = cleanTitle(rawTitle);
    var artist = cleanArtist(rawArtist);
    final sep = RegExp(r'\s+[-\u2013\u2014]\s+').firstMatch(title);
    if (sep != null) {
      final left = title.substring(0, sep.start).trim();
      final right = title.substring(sep.end).trim();
      if (left.isNotEmpty && right.isNotEmpty) {
        final leftNorm = _norm(left);
        final artistNorm = _norm(artist);
        final split =
            _looksUnknown(artist) ||
            leftNorm == artistNorm ||
            (artistNorm.isNotEmpty &&
                (leftNorm.contains(artistNorm) ||
                    artistNorm.contains(leftNorm)));
        if (split) {
          artist = cleanArtist(left);
          title = cleanTitle(right);
        }
      }
    }
    if (_looksUnknown(artist) && !_looksUnknown(rawArtist)) {
      artist = cleanArtist(rawArtist);
    }
    return (
      title: title.isEmpty ? rawTitle.trim() : title,
      artist: artist.isEmpty ? rawArtist.trim() : artist,
    );
  }

  /// Ordered lyric-search candidates, cleanest first. Handles
  /// `"Artist - Song (Official Video) [feat. X]"`, channel-suffixed artists,
  /// and bracketed version tags.
  static List<({String title, String artist})> lyricsCandidates(
    String rawTitle,
    String rawArtist,
  ) {
    final cleaned = clean(rawTitle: rawTitle, rawArtist: rawArtist);
    final out = <({String title, String artist})>[];
    final seen = <String>{};
    void add(String title, String artist) {
      final t = _collapse(title);
      final a = _collapse(artist);
      if (t.isEmpty) return;
      final key = '${t.toLowerCase()}|${a.toLowerCase()}';
      if (seen.add(key)) out.add((title: t, artist: a));
    }

    add(cleaned.title, cleaned.artist);
    // Drop feat clauses for a broader lyric match.
    final noFeat = _collapse(
      cleaned.title.replaceAll(_featBracket, ' ').replaceAll(_featTail, ' '),
    );
    add(noFeat, cleaned.artist);
    // Drop remaining bracketed version tags, e.g. "(Remix)" / "(Live)".
    final bare = _collapse(noFeat.replaceAll(_allBrackets, ' '));
    add(bare, cleaned.artist);
    // If the title still starts with "Artist - Song", try splitting it.
    final sep = RegExp(r'\s+[-\u2013\u2014]\s+').firstMatch(bare);
    if (sep != null) {
      final left = bare.substring(0, sep.start).trim();
      final right = bare.substring(sep.end).trim();
      if (left.isNotEmpty && right.isNotEmpty) {
        add(right, _looksUnknown(cleaned.artist) ? left : cleaned.artist);
        add(right, left);
      }
    }
    return out;
  }
}
