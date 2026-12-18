import 'dart:convert';

/// Stable identity for a filesystem path (FNV-1a 32-bit over UTF-8 bytes).
///
/// Catalog/favorite/playlist ids derived from paths must survive rescans
/// and process restarts. [String.hashCode] carries no cross-run stability
/// guarantee, and positional enumeration ids silently repoint persisted
/// references at other files whenever the library changes — deriving ids
/// from the path avoids both failure modes.
int stablePathId(String path) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(path)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash & 0x7fffffff;
}
