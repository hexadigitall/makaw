import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

import '../../../../core/storage/bookmark_service.dart';
import 'password_service.dart';

class ImportResult {
  final int bookmarksImported;
  final int passwordsImported;
  final int updatedPasswords;
  final int skippedPasswords;
  final List<String> errors;

  ImportResult({
    this.bookmarksImported = 0,
    this.passwordsImported = 0,
    this.updatedPasswords = 0,
    this.skippedPasswords = 0,
    this.errors = const [],
  });

  bool get hasErrors => errors.isNotEmpty;
  String get summary {
    final parts = <String>[];
    if (bookmarksImported > 0) parts.add('$bookmarksImported bookmarks');
    if (passwordsImported > 0 || updatedPasswords > 0 || skippedPasswords > 0) {
      final passBits = <String>[];
      if (passwordsImported > 0) passBits.add('$passwordsImported imported');
      if (updatedPasswords > 0) passBits.add('$updatedPasswords updated');
      if (skippedPasswords > 0) passBits.add('$skippedPasswords skipped');
      parts.add('passwords (${passBits.join(', ')})');
    }
    if (parts.isEmpty) {
      if (hasErrors) return errors.first;
      return 'Nothing imported';
    }
    final result = 'Processed ${parts.join(', ')}';
    if (hasErrors) return '$result (${errors.length} errors)';
    return result;
  }
}

/// Parsed preview of a multi-browser CSV file before committing to [PasswordService].
class ParsedPasswordCsv {
  final List<({String url, String domain, String username, String password})>
      validRows;
  final int skippedInvalid;
  final List<String> errors;

  const ParsedPasswordCsv({
    this.validRows = const [],
    this.skippedInvalid = 0,
    this.errors = const [],
  });
}

class ImportService {
  ImportService({PasswordService? passwords})
    : _passwords = passwords ?? passwordService;

  final PasswordService _passwords;

  Future<ImportResult> pickAndImportBookmarks() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['html', 'htm'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) {
      return ImportResult();
    }
    final file = result.files.single;
    final content = await _readPickedText(file);
    if (content == null) return ImportResult();
    return importBookmarksHtml(content);
  }

  static Future<String?> _readPickedText(dynamic file) async {
    final path = file.path as String?;
    if (path != null && path.isNotEmpty) {
      return File(path).readAsString();
    }
    final bytes = file.bytes as List<int>?;
    if (bytes != null && bytes.isNotEmpty) {
      return utf8.decode(bytes, allowMalformed: true);
    }
    return null;
  }

  /// Opens the system CSV file picker using an external-picker lease so
  /// Android lifecycle pause during file selection does not re-lock the vault.
  Future<ParsedPasswordCsv?> pickAndPreviewPasswordsCsv() async {
    if (_passwords.isLocked) {
      return const ParsedPasswordCsv(
        errors: ['Passwords are locked. Unlock Passwords before importing.'],
      );
    }
    final result = await _passwords.runWithExternalPickerLease(
      () => FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv', 'txt'],
        withData: true,
      ),
    );
    if (result == null || result.files.isEmpty) {
      return null;
    }
    final content = await _readPickedText(result.files.single);
    if (content == null) return null;
    return parsePasswordsCsv(content);
  }

  Future<ImportResult> pickAndImportPasswords({
    bool updateExisting = false,
  }) async {
    if (_passwords.isLocked) {
      return ImportResult(
        errors: ['Passwords are locked. Unlock Passwords before importing.'],
      );
    }
    final result = await _passwords.runWithExternalPickerLease(
      () => FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv', 'txt'],
        withData: true,
      ),
    );
    if (result == null || result.files.isEmpty) {
      return ImportResult();
    }
    final content = await _readPickedText(result.files.single);
    if (content == null) return ImportResult();
    return importPasswordsCsv(content, updateExisting: updateExisting);
  }

  /// Parses a Netscape bookmark HTML export and stores every new link via
  /// [BookmarkService] (previously counted but never persisted). Existing
  /// URLs are skipped so re-imports stay idempotent.
  Future<ImportResult> importBookmarksHtml(String html) async {
    var count = 0;
    final errors = <String>[];

    final linkRegex = RegExp(
      r'<A\s+HREF="([^"]*)"[^>]*>(.*?)</A>',
      caseSensitive: false,
      dotAll: true,
    );

    for (final match in linkRegex.allMatches(html)) {
      try {
        final url = match.group(1)!.trim();
        if (!url.startsWith('http://') && !url.startsWith('https://')) {
          continue;
        }
        if (await BookmarkService.getByUrl(url) != null) continue;
        final title = _cleanBookmarkTitle(match.group(2), url);
        final now = DateTime.now();
        await BookmarkService.addBookmark(
          Bookmark(title: title, url: url, createdAt: now, updatedAt: now),
        );
        count++;
      } catch (e) {
        errors.add('Error parsing bookmark: $e');
      }
    }

    return ImportResult(bookmarksImported: count, errors: errors);
  }

  static String _cleanBookmarkTitle(String? raw, String url) {
    var title = (raw ?? '').replaceAll(RegExp(r'<[^>]*>'), ' ');
    title = title
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (title.isNotEmpty) return title;
    final host = Uri.tryParse(url)?.host ?? '';
    return host.isNotEmpty ? host : url;
  }

  /// Parses multi-line RFC 4180 CSV content (Chrome, Edge, Brave, Firefox,
  /// Safari, Bitwarden, 1Password, KeePass) into candidate login rows.
  static ParsedPasswordCsv parsePasswordsCsv(String csv) {
    final table = parseCsvTable(csv);
    if (table.isEmpty) {
      return const ParsedPasswordCsv();
    }
    final headers = table.first.map((s) => s.trim().toLowerCase()).toList();

    // Column resolution is exact-match first, contains-match second, and
    // the username fallback must never land on a URL-ish column. (The
    // Windows 3.15.0 importer once mapped Chrome's `name`/hostname column
    // into Username, corrupting most of the vault; Android's previous
    // `contains('login')` fallback had the same failure mode via
    // Bitwarden's `login_uri` column.)
    int findColumn(List<String> exact, List<String> containsTokens,
        {List<String> excludeTokens = const []}) {
      for (final name in exact) {
        final i = headers.indexOf(name);
        if (i >= 0) return i;
      }
      for (var i = 0; i < headers.length; i++) {
        final h = headers[i];
        if (excludeTokens.any(h.contains)) continue;
        if (containsTokens.any(h.contains)) return i;
      }
      return -1;
    }

    final resolvedUrlIdx = findColumn(
      const ['url', 'site', 'hostname', 'origin', 'website', 'login_uri', 'uri', 'httprealm'],
      const ['url', 'uri'],
    );

    final usernameIdx = findColumn(
      const [
        'username',
        'user_name',
        'login_username',
        'user',
        'userid',
        'user_id',
        'email',
        'login',
      ],
      const ['user'],
      excludeTokens: const ['url', 'uri', 'host', 'site', 'origin'],
    );
    final passwordIdx = findColumn(
      const ['password', 'passwd', 'login_password', 'pass'],
      const ['pass'],
      excludeTokens: const ['passkey'],
    );

    if (resolvedUrlIdx < 0 || usernameIdx < 0 || passwordIdx < 0) {
      return const ParsedPasswordCsv(
        errors: [
          'Unrecognized CSV format. Expected columns: url, username, password',
        ],
      );
    }

    final validRows =
        <({String url, String domain, String username, String password})>[];
    final errors = <String>[];
    var skippedInvalid = 0;

    for (var i = 1; i < table.length; i++) {
      final cols = table[i];
      if (cols.every((c) => c.trim().isEmpty)) continue;
      if (cols.length <= resolvedUrlIdx ||
          cols.length <= usernameIdx ||
          cols.length <= passwordIdx) {
        skippedInvalid++;
        continue;
      }
      final url = cols[resolvedUrlIdx].trim();
      final username = cols[usernameIdx].trim();
      // Preserve exact password characters (including leading/trailing spaces).
      final password = cols[passwordIdx];
      final lowerUrl = url.toLowerCase();
      if (url.isEmpty ||
          username.isEmpty ||
          password.isEmpty ||
          lowerUrl.startsWith('chrome://') ||
          lowerUrl.startsWith('edge://') ||
          lowerUrl.startsWith('about:')) {
        skippedInvalid++;
        continue;
      }
      final parsedHost = Uri.tryParse(url)?.host ?? '';
      final domain = parsedHost.isNotEmpty
          ? parsedHost.replaceFirst('www.', '')
          : url;
      // Corruption guard (Windows 3.15.0 incident): a username that is
      // the URL/host itself, or an http(s) URL, is a mis-mapped column —
      // never import it as a credential.
      if (PasswordService.isCorruptUsername(
        username,
        url: url,
        domain: domain,
      )) {
        skippedInvalid++;
        continue;
      }
      validRows.add((
        url: url,
        domain: domain,
        username: username,
        password: password,
      ));
    }

    return ParsedPasswordCsv(
      validRows: validRows,
      skippedInvalid: skippedInvalid,
      errors: errors,
    );
  }

  Future<ImportResult> importPasswordsCsv(
    String csv, {
    bool updateExisting = false,
  }) async {
    if (_passwords.isLocked) {
      return ImportResult(
        errors: ['Passwords are locked. Unlock Passwords before importing.'],
      );
    }
    final parsed = parsePasswordsCsv(csv);
    if (parsed.errors.isNotEmpty && parsed.validRows.isEmpty) {
      return ImportResult(errors: parsed.errors);
    }
    if (parsed.validRows.isEmpty) {
      return ImportResult(skippedPasswords: parsed.skippedInvalid);
    }
    try {
      final batch = await _passwords.importBatch(
        parsed.validRows,
        updateExisting: updateExisting,
      );
      return ImportResult(
        passwordsImported: batch.imported,
        updatedPasswords: batch.updated,
        skippedPasswords: batch.skipped + parsed.skippedInvalid,
        errors: [...parsed.errors, ...batch.errors],
      );
    } on PasswordVaultLockedException {
      return ImportResult(
        errors: ['Passwords were locked before import finished.'],
      );
    }
  }

  /// Formats all [entries] in Chrome / Edge / Brave / Firefox / Safari /
  /// Bitwarden-compatible RFC 4180 CSV format (`name,url,username,password,note`).
  static String formatPasswordsCsv(List<PasswordEntry> entries) {
    final buf = StringBuffer('name,url,username,password,note\r\n');
    for (final e in entries) {
      final url = e.url.isNotEmpty
          ? e.url
          : (e.domain.contains('://') ? e.domain : 'https://${e.domain}');
      buf.writeAll([
        _csvEscape(e.domain),
        _csvEscape(url),
        _csvEscape(e.username),
        _csvEscape(e.password),
        _csvEscape(''),
      ], ',');
      buf.write('\r\n');
    }
    return buf.toString();
  }

  /// Exports unlocked vault entries as a Chrome-compatible CSV into [dir]
  /// using atomic temp-file write + rename.
  Future<File> exportPasswordsToDirectory(Directory dir) async {
    if (_passwords.isLocked) {
      throw const PasswordVaultLockedException(
        'Unlock Passwords before exporting.',
      );
    }
    final entries = await _passwords.getAll();
    final csv = formatPasswordsCsv(entries);
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    final now = DateTime.now();
    final stamp =
        '${now.year.toString().padLeft(4, '0')}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}-'
        '${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}'
        '${now.second.toString().padLeft(2, '0')}';
    final target = File(p.join(dir.path, 'makaw-passwords-$stamp.csv'));
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(csv);
    return tmp.rename(target.path);
  }

  static String _csvEscape(String raw) {
    if (raw.contains(',') ||
        raw.contains('"') ||
        raw.contains('\n') ||
        raw.contains('\r')) {
      return '"${raw.replaceAll('"', '""')}"';
    }
    return raw;
  }

  /// Full RFC 4180 CSV parser supporting UTF-8 BOM, escaped quotes, and
  /// multiline quoted values (such as browser password export notes).
  static List<List<String>> parseCsvTable(String rawCsv) {
    var input = rawCsv;
    if (input.startsWith('\uFEFF')) {
      input = input.substring(1);
    }
    if (input.trim().isEmpty) return const [];

    final rows = <List<String>>[];
    var row = <String>[];
    var cell = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < input.length && input[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == ',' && !inQuotes) {
        row.add(cell.toString());
        cell = StringBuffer();
      } else if ((ch == '\n' || ch == '\r') && !inQuotes) {
        if (ch == '\r' && i + 1 < input.length && input[i + 1] == '\n') {
          i++;
        }
        row.add(cell.toString());
        rows.add(row);
        row = <String>[];
        cell = StringBuffer();
      } else {
        cell.write(ch);
      }
    }

    if (cell.isNotEmpty || row.isNotEmpty) {
      row.add(cell.toString());
      rows.add(row);
    }
    return rows;
  }

}

final importService = ImportService();
