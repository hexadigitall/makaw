import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Persists per-chapter reader notes for an EPUB document.
///
/// Notes are keyed by 0-based chapter index and stored per book file so two
/// books in the same folder never share notes. Mirrors the native Windows
/// EPUB reader (`EpubNoteBox` / `_epubNotes` keyed `"bookId:ch"`).
class EpubChapterNotesService {
  EpubChapterNotesService._();

  static const String _notesPrefix = 'epub_chapter_notes_v1_';

  /// Deterministic FNV-1a 32-bit hash so stored keys survive app restarts.
  static int _stableHash(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }

  static String storageKey(String filePath) =>
      '$_notesPrefix${_stableHash(filePath).toRadixString(16)}';

  /// Decodes the persisted map (chapterIndex -> note), dropping invalid and
  /// empty entries instead of failing the whole book.
  static Map<int, String> decode(String? raw) {
    final result = <int, String>{};
    if (raw == null || raw.isEmpty) return result;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return result;
      for (final entry in decoded.entries) {
        final index = int.tryParse('${entry.key}');
        final text = entry.value;
        if (index == null || index < 0 || text is! String) continue;
        final trimmed = text.trim();
        if (trimmed.isEmpty) continue;
        result[index] = trimmed;
      }
    } catch (_) {}
    return result;
  }

  static String encode(Map<int, String> notes) {
    final keys = notes.keys.where((k) => k >= 0).toList()..sort();
    final map = <String, String>{
      for (final key in keys)
        if (notes[key]!.trim().isNotEmpty) '$key': notes[key]!.trim(),
    };
    return jsonEncode(map);
  }

  static Future<Map<int, String>> load(String filePath) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return decode(prefs.getString(storageKey(filePath)));
    } catch (_) {
      return <int, String>{};
    }
  }

  static Future<void> save(String filePath, Map<int, String> notes) async {
    final prefs = await SharedPreferences.getInstance();
    final cleaned = <int, String>{
      for (final entry in notes.entries)
        if (entry.key >= 0 && entry.value.trim().isNotEmpty)
          entry.key: entry.value.trim(),
    };
    if (cleaned.isEmpty) {
      await prefs.remove(storageKey(filePath));
    } else {
      await prefs.setString(storageKey(filePath), encode(cleaned));
    }
  }
}

/// A single case-insensitive search hit inside an EPUB chapter's plain text.
class EpubSearchHit {
  final int chapterIndex;

  /// 0-based occurrence number of the query within [chapterIndex].
  final int occurrence;
  final String snippet;

  const EpubSearchHit({
    required this.chapterIndex,
    required this.occurrence,
    required this.snippet,
  });
}

/// Searches every chapter's plain text for [query], returning each
/// non-overlapping case-insensitive occurrence (up to [maxHits]) with a
/// whitespace-collapsed context snippet around the match.
List<EpubSearchHit> searchEpubChapters({
  required List<String> chapterPlainTexts,
  required String query,
  int maxHits = 60,
  int contextBefore = 35,
  int contextAfter = 75,
}) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty || maxHits <= 0) return const [];
  final hits = <EpubSearchHit>[];
  for (var ch = 0; ch < chapterPlainTexts.length && hits.length < maxHits; ch++) {
    final plain = chapterPlainTexts[ch];
    if (plain.isEmpty) continue;
    final lower = plain.toLowerCase();
    var occurrence = 0;
    var from = 0;
    while (hits.length < maxHits) {
      final idx = lower.indexOf(needle, from);
      if (idx < 0) break;
      final start = (idx - contextBefore).clamp(0, plain.length);
      final end = (idx + needle.length + contextAfter).clamp(0, plain.length);
      hits.add(
        EpubSearchHit(
          chapterIndex: ch,
          occurrence: occurrence,
          snippet: plain
              .substring(start, end)
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim(),
        ),
      );
      occurrence++;
      from = idx + needle.length;
    }
  }
  return hits;
}
