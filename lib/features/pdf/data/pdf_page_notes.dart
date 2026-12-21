import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/platform/session_paths.dart';

/// A sticky note attached to a single 1-based page of a PDF document.
class PdfPageNote {
  final int page;
  final String text;
  final DateTime updatedAt;

  const PdfPageNote({
    required this.page,
    required this.text,
    required this.updatedAt,
  });

  PdfPageNote copyWith({int? page, String? text, DateTime? updatedAt}) =>
      PdfPageNote(
        page: page ?? this.page,
        text: text ?? this.text,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toJson() => {
        'text': text,
        'updatedAt': updatedAt.toIso8601String(),
      };

  static PdfPageNote? fromJson(int page, Object? raw) {
    if (page < 1 || raw is! Map) return null;
    final text = raw['text'];
    if (text is! String || text.trim().isEmpty) return null;
    final stamp = raw['updatedAt'];
    return PdfPageNote(
      page: page,
      text: text.trim(),
      updatedAt: (stamp is String ? DateTime.tryParse(stamp) : null) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// Persists per-page PDF sticky notes and view rotation, and exports notes to
/// Markdown. Mirrors the native Windows PDF reader's `doc-notes.json` behavior
/// (sticky note per page, jump list, Markdown export, 90° rotation).
class PdfPageNotesService {
  PdfPageNotesService._();

  static const String _notesPrefix = 'pdf_notes_v1_';
  static const String _rotationPrefix = 'pdf_rotation_v1_';

  /// Deterministic FNV-1a 32-bit hash so keys survive app restarts.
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

  static String rotationStorageKey(String filePath) =>
      '$_rotationPrefix${_stableHash(filePath).toRadixString(16)}';

  /// Decodes the persisted map (page -> note), dropping invalid/empty entries.
  static Map<int, PdfPageNote> decode(String? raw) {
    final result = <int, PdfPageNote>{};
    if (raw == null || raw.isEmpty) return result;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return result;
      for (final entry in decoded.entries) {
        final page = int.tryParse('${entry.key}');
        if (page == null) continue;
        final note = PdfPageNote.fromJson(page, entry.value);
        if (note != null) result[note.page] = note;
      }
    } catch (_) {}
    return result;
  }

  static String encode(Map<int, PdfPageNote> notes) {
    final ordered = notes.values
        .where((n) => n.page >= 1 && n.text.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => a.page.compareTo(b.page));
    final map = <String, dynamic>{
      for (final note in ordered) '${note.page}': note.toJson(),
    };
    return jsonEncode(map);
  }

  static Future<Map<int, PdfPageNote>> load(String filePath) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return decode(prefs.getString(storageKey(filePath)));
    } catch (_) {
      return <int, PdfPageNote>{};
    }
  }

  static Future<void> save(String filePath, Map<int, PdfPageNote> notes) async {
    final prefs = await SharedPreferences.getInstance();
    final cleaned = <int, PdfPageNote>{
      for (final note in notes.values)
        if (note.page >= 1 && note.text.trim().isNotEmpty)
          note.page: note.copyWith(text: note.text.trim()),
    };
    if (cleaned.isEmpty) {
      await prefs.remove(storageKey(filePath));
    } else {
      await prefs.setString(storageKey(filePath), encode(cleaned));
    }
  }

  static Future<int> loadRotation(String filePath) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getInt(rotationStorageKey(filePath)) ?? 0;
      return raw.clamp(0, 3);
    } catch (_) {
      return 0;
    }
  }

  static Future<void> saveRotation(String filePath, int quarterTurns) async {
    final prefs = await SharedPreferences.getInstance();
    final normalized = quarterTurns % 4;
    if (normalized == 0) {
      await prefs.remove(rotationStorageKey(filePath));
    } else {
      await prefs.setInt(rotationStorageKey(filePath), normalized);
    }
  }

  /// Builds the Markdown export for all notes, ordered by page number.
  static String buildMarkdownExport({
    required String title,
    required Map<int, PdfPageNote> notes,
  }) {
    final ordered = notes.values
        .where((n) => n.page >= 1 && n.text.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => a.page.compareTo(b.page));
    final heading = title.trim().isEmpty ? 'Untitled PDF' : title.trim();
    final buffer = StringBuffer()
      ..writeln('# Notes for $heading')
      ..writeln();
    for (final note in ordered) {
      buffer
        ..writeln('## Page ${note.page}')
        ..writeln(note.text.trim())
        ..writeln();
    }
    return buffer.toString();
  }

  /// `<document>-notes.md` with filesystem-unsafe characters replaced.
  static String exportFileName(String filePathOrTitle) {
    var base = p.basenameWithoutExtension(filePathOrTitle.trim());
    base = base
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (base.isEmpty) base = 'document';
    return '$base-notes.md';
  }

  static Future<File> exportMarkdown({
    required String filePath,
    required String title,
    required Map<int, PdfPageNote> notes,
    String? directory,
  }) async {
    final dir = directory ?? await SessionPaths.downloadsDir();
    final target = Directory(dir);
    if (!await target.exists()) {
      await target.create(recursive: true);
    }
    final file = File(p.join(dir, exportFileName(filePath)));
    await file.writeAsString(
      buildMarkdownExport(title: title, notes: notes),
      encoding: utf8,
      flush: true,
    );
    return file;
  }
}
