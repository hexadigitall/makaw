/// Universal Makaw user-facing brand names (Craft & Horizon + Crisp Plain).
///
/// Shared across platforms. Internal route/command/database IDs stay stable;
/// each surface keeps its plain workspace alias searchable and accessible.
class MakawBrand {
  MakawBrand._();

  static const String home = 'Perch';
  static const String homeAlias = 'Home';

  static const String media = 'Lounge';
  static const String mediaAlias = 'Media';

  static const String music = 'Echo';
  static const String musicAlias = 'Music';

  static const String video = 'Cinema';
  static const String videoAlias = 'Video';

  static const String documents = 'Folio';
  static const String documentsAlias = 'Documents';

  static const String docs = 'Docs';
  static const String sheets = 'Sheets';
  static const String slides = 'Slides';
  static const String tex = 'TeX';
  static const String pdf = 'PDF';
  static const String shelf = 'Shelf';
  static const String jot = 'Jot';

  static const String browser = 'Compass';
  static const String browserAlias = 'Browser';

  static const String studio = 'Anvil';
  static const String studioAlias = 'Studio';

  static const String shell = 'Shell';
  static const String shellAlias = 'Terminal';

  static const String gallery = 'Iris';
  static const String galleryAlias = 'Gallery';
  static const String photosAlias = 'Photos';

  static const String files = 'Files';
  static const String filesAlias = 'File Explorer';

  /// Browser private mode. Kept distinct from [vault] (private storage) so the
  /// two tools never share the same user-facing name.
  static const String incognito = 'Incognito';
  static const String incognitoAlias = 'Private Browsing';

  /// App-private locked storage for sensitive media and downloads.
  static const String vault = 'Vault';
  static const String vaultAlias = 'Private Folder';

  static const String homeLabel = '$home ($homeAlias)';
  static const String mediaLabel = '$media ($mediaAlias)';
  static const String musicLabel = '$music ($musicAlias)';
  static const String videoLabel = '$video ($videoAlias)';
  static const String documentsLabel = '$documents ($documentsAlias)';
  static const String browserLabel = '$browser ($browserAlias)';
  static const String studioLabel = '$studio ($studioAlias)';
  static const String shellLabel = '$shell ($shellAlias)';
  static const String galleryLabel = '$gallery ($galleryAlias)';
  static const String photosLabel = '$gallery ($photosAlias)';
  static const String filesLabel = '$files ($filesAlias)';
  static const String incognitoLabel = '$incognito ($incognitoAlias)';
  static const String vaultLabel = '$vault ($vaultAlias)';

  static String dual(String brand, String alias) =>
      brand == alias ? brand : '$brand ($alias)';

  /// Matches a user query against the brand name, its plain alias, and any
  /// extra keywords (e.g. tool views or format names).
  static bool matchesQuery(
    String query,
    String brand,
    String alias, [
    Iterable<String> extras = const [],
  ]) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (brand.toLowerCase().contains(q)) return true;
    if (alias.toLowerCase().contains(q)) return true;
    for (final extra in extras) {
      if (extra.toLowerCase().contains(q)) return true;
    }
    return false;
  }
}
