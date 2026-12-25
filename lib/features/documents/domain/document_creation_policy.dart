/// Pure-Dart creation policy for Folio (Documents) "New" entries.
///
/// Defines which entry types the `+` create menu offers, their on-disk
/// extensions, default name stems, starter templates, and the entry-name
/// sanitization shared by create and rename flows. No IO lives here so every
/// rule is unit-testable without a filesystem.
library;

/// Entry types creatable from the Folio `+` menu.
///
/// Text kinds (notes/text/TeX/HTML) are written as starter templates and
/// edited in the Jot editor; CSV opens in the Sheets editor. Binary Office
/// kinds — Document (`.docx`), Sheet (`.xlsx`) and Slides (`.pptx`) — are
/// built as real OOXML packages by `OfficeDocumentWriters` and edit through
/// the Jot, Sheets and Slides editors respectively (AN-PARITY-DOCS/SHEETS/
/// SLIDES).
enum FolioCreateKind {
  folder,
  note,
  document,
  text,
  tex,
  spreadsheet,
  workbook,
  slides,
  webPage,
}

extension FolioCreateKindX on FolioCreateKind {
  /// File extension without the leading dot; empty for folders.
  String get extension => switch (this) {
        FolioCreateKind.folder => '',
        FolioCreateKind.note => 'md',
        FolioCreateKind.document => 'docx',
        FolioCreateKind.text => 'txt',
        FolioCreateKind.tex => 'tex',
        FolioCreateKind.spreadsheet => 'csv',
        FolioCreateKind.workbook => 'xlsx',
        FolioCreateKind.slides => 'pptx',
        FolioCreateKind.webPage => 'html',
      };

  bool get isFolder => this == FolioCreateKind.folder;

  /// True for OOXML packages produced by the binary writers rather than
  /// [templateFor] text starters.
  bool get isBinaryOffice =>
      this == FolioCreateKind.document ||
      this == FolioCreateKind.workbook ||
      this == FolioCreateKind.slides;

  /// Name stem used when the user leaves the name field empty.
  String get defaultStem => switch (this) {
        FolioCreateKind.folder => 'New Folder',
        FolioCreateKind.note => 'Untitled Note',
        FolioCreateKind.document => 'Untitled Document',
        FolioCreateKind.text => 'Untitled',
        FolioCreateKind.tex => 'Untitled',
        FolioCreateKind.spreadsheet => 'Untitled Sheet',
        FolioCreateKind.workbook => 'Untitled Sheet',
        FolioCreateKind.slides => 'Untitled Slides',
        FolioCreateKind.webPage => 'Untitled Page',
      };

  /// True for kinds edited as plain text in the Jot editor.
  bool get isEditableText =>
      this == FolioCreateKind.note ||
      this == FolioCreateKind.document ||
      this == FolioCreateKind.text ||
      this == FolioCreateKind.tex;
}

/// Extensions treated as editable by the Jot editor. `.docx` is included:
/// Jot reads the package back to markdown-lite and saves it as a real DOCX
/// again (`OfficeDocumentWriters`).
const Set<String> jotEditableExtensions = {
  'md',
  'markdown',
  'txt',
  'tex',
  'latex',
  'html',
  'htm',
  'docx',
};

bool isJotEditableFileName(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot < 0 || dot == fileName.length - 1) return false;
  return jotEditableExtensions.contains(fileName.substring(dot + 1).toLowerCase());
}

bool _isIllegalEntryChar(int c) {
  // Path separators, Windows-illegal characters, and control characters all
  // become word separators instead of ever reaching the filesystem.
  if (c <= 0x20 || c == 0x7F) return true;
  if (c == 0x2F || c == 0x5C) return true; // slash, backslash
  if (c == 0x3C || c == 0x3E || c == 0x3A) return true; // < > :
  if (c == 0x22 || c == 0x7C || c == 0x3F || c == 0x2A) return true; // " | ? *
  return false;
}

/// Collapses arbitrary user input into a single safe entry stem.
///
/// Illegal characters and path separators become spaces, whitespace runs
/// collapse, and trailing dots/spaces (hostile on Windows) are stripped.
/// Returns an empty string when nothing usable remains.
String sanitizeEntryStem(String raw) {
  final buf = StringBuffer();
  var pendingSpace = false;
  for (final c in raw.codeUnits) {
    if (_isIllegalEntryChar(c)) {
      pendingSpace = buf.isNotEmpty;
      continue;
    }
    if (pendingSpace) {
      buf.write(' ');
      pendingSpace = false;
    }
    buf.writeCharCode(c);
  }
  var s = buf.toString();
  while (s.endsWith('.')) {
    s = s.substring(0, s.length - 1);
  }
  if (s.length > 80) s = s.substring(0, 80).trim();
  return s;
}

/// Full on-disk file name for [kind] from raw user input.
///
/// Falls back to the kind's [FolioCreateKindX.defaultStem] when the sanitized
/// stem is empty, and appends the kind extension exactly once.
String fileNameForCreate(FolioCreateKind kind, String rawName) {
  var stem = sanitizeEntryStem(rawName);
  if (stem.isEmpty) stem = kind.defaultStem;
  final ext = kind.extension;
  if (ext.isEmpty) return stem;
  if (stem.toLowerCase().endsWith('.$ext')) return stem;
  return '$stem.$ext';
}

/// Sanitized rename target, or null when the input cannot name an entry.
String? sanitizeRenameName(String raw) {
  final s = sanitizeEntryStem(raw);
  if (s.isEmpty || s == '.' || s == '..') return null;
  return s;
}

String _escapeTeX(String value) {
  final bs = String.fromCharCode(0x5C);
  return value
      .replaceAll(bs, ' ')
      .replaceAll('%', '$bs%')
      .replaceAll('#', '$bs#');
}

String _escapeHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// Starter content for a freshly created file. Always non-empty for text
/// kinds: the document scanner skips zero-byte files, so an empty file
/// would be invisible in the library. Binary Office kinds (Document, Sheet,
/// Slides) return an empty string — they are produced as OOXML packages by
/// `OfficeDocumentWriters` instead of text templates.
String templateFor(FolioCreateKind kind, String title) {
  final safeTitle = title.trim().isEmpty ? kind.defaultStem : title.trim();
  final bs = String.fromCharCode(0x5C);
  final b = StringBuffer();
  switch (kind) {
    case FolioCreateKind.folder:
    case FolioCreateKind.document:
    case FolioCreateKind.workbook:
    case FolioCreateKind.slides:
      break;
    case FolioCreateKind.note:
      b.writeln('# $safeTitle');
      b.writeln();
    case FolioCreateKind.text:
      b.writeln(safeTitle);
      b.writeln();
    case FolioCreateKind.tex:
      b.writeln('${bs}documentclass{article}');
      b.writeln('${bs}title{${_escapeTeX(safeTitle)}}');
      b.writeln('${bs}author{Makaw}');
      b.writeln('${bs}begin{document}');
      b.writeln('${bs}maketitle');
      b.writeln();
      b.writeln('${bs}end{document}');
    case FolioCreateKind.spreadsheet:
      b.writeln('Name,Value,Notes');
      b.writeln('Example,1,Edit me');
    case FolioCreateKind.webPage:
      b.writeln('<!DOCTYPE html>');
      b.writeln('<html lang="en">');
      b.writeln('<head>');
      b.writeln('<meta charset="utf-8">');
      b.writeln('<title>${_escapeHtml(safeTitle)}</title>');
      b.writeln('</head>');
      b.writeln('<body>');
      b.writeln('<h1>${_escapeHtml(safeTitle)}</h1>');
      b.writeln('<p>Created with Makaw Folio.</p>');
      b.writeln('</body>');
      b.writeln('</html>');
  }
  return b.toString();
}
