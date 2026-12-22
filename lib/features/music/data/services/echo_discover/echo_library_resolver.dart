import '../../../domain/entities/song_info.dart';
import 'echo_catalog.dart';

/// Chart-to-library matcher (`EchoLibraryResolver`): normalized
/// title+artist keys link catalog tracks to already-downloaded local
/// songs. Matched preview-only tracks become In Library (playable);
/// downloadable tracks keep their download badge semantics.
class EchoLibraryResolver {
  EchoLibraryResolver._();

  static const Map<String, String> _fold = {
    'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'æ': 'ae',
    'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
    'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
    'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o',
    'œ': 'oe', 'ß': 'ss', 'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
    'ý': 'y', 'ÿ': 'y', 'ł': 'l', 'đ': 'd',
  };

  static String _clean(String s) {
    var t = s.toLowerCase();
    t = t.replaceAll(
        RegExp(r'[\(\[]\s*(feat\.?|ft\.?|featuring)\b[^\)\]]*[\)\]]'), ' ');
    t = t.replaceAll(RegExp(r'\b(feat\.?|ft\.?|featuring)\b.*$'), ' ');
    final b = StringBuffer();
    for (final unit in t.codeUnits) {
      final ch = String.fromCharCode(unit);
      final folded = _fold[ch] ?? ch;
      for (final fu in folded.codeUnits) {
        final isAlnum =
            (fu >= 48 && fu <= 57) || (fu >= 97 && fu <= 122);
        b.write(isAlnum ? String.fromCharCode(fu) : ' ');
      }
    }
    return b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String normalizeKey(String title, String artist) =>
      '${_clean(title)}|${_clean(artist)}';

  /// Annotates catalog [playlists] with local matches from [localSongs].
  /// Returns the same playlist objects (tracks mutated in place).
  static List<EchoCuratedPlaylist> resolvePlaylists(
    List<EchoCuratedPlaylist> playlists,
    List<SongInfo> localSongs,
  ) {
    if (localSongs.isEmpty) return playlists;
    final byKey = <String, SongInfo>{};
    for (final s in localSongs) {
      byKey.putIfAbsent(
        normalizeKey(
            s.title.trim().isNotEmpty ? s.title : s.displayTitle, s.artist),
        () => s,
      );
    }
    for (final playlist in playlists) {
      for (final track in playlist.tracks) {
        final match = byKey[normalizeKey(track.title, track.artist)];
        if (match != null) {
          track.resolvedLocalPath = match.filePath;
          if (track.availability == EchoAvailability.preview30sOnly) {
            track.availability = EchoAvailability.inLocalLibrary;
          }
        } else {
          track.resolvedLocalPath = null;
        }
      }
    }
    return playlists;
  }
}
