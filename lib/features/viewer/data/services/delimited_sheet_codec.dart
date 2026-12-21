/// Lossless delimited-sheet codec (CSV/TSV) shared by the read-only
/// spreadsheet viewer and the editable sheet editor.
///
/// Decoding follows RFC 4180 quoting (embedded delimiters/newlines kept,
/// doubled quotes unescape). The editor uses lossless defaults: every row
/// (including fully empty ones) and every field's whitespace survive a
/// decode/encode round trip. The viewer passes `preserveEmptyRows: false`
/// and `trimUnquoted: true` to keep its historical display behavior.
library;

final String _tab = String.fromCharCode(9);
final String _lf = String.fromCharCode(10);
final String _cr = String.fromCharCode(13);

class DelimitedSheetCodec {
  DelimitedSheetCodec._();

  /// Heuristic delimiter detection over the first lines.
  static String detectDelimiter(String raw) {
    final sample = raw
        .split(_lf)
        .take(5)
        .map((l) => l.endsWith(_cr) ? l.substring(0, l.length - 1) : l)
        .join(_lf);
    final candidates = <String>[',', ';', _tab, '|'];
    var best = ',';
    var bestCount = 0;
    for (final c in candidates) {
      final count = c.allMatches(sample).length;
      if (count > bestCount) {
        bestCount = count;
        best = c;
      }
    }
    return best;
  }

  /// Decodes [raw] into rows of fields.
  ///
  /// Quoted field bytes are data verbatim. Unquoted fields are preserved
  /// exactly unless [trimUnquoted] is set. Fully-empty rows are kept unless
  /// [preserveEmptyRows] is false. [maxRows] stops consumption once reached
  /// (viewer safety cap), mirroring the historical loop guard.
  static List<List<String>> decode(
    String raw, {
    required String delimiter,
    bool preserveEmptyRows = true,
    bool trimUnquoted = false,
    int? maxRows,
  }) {
    final rows = <List<String>>[];
    var row = <String>[];
    final buf = StringBuffer();
    var inQuotes = false;
    var fieldQuoted = false;
    var sawContent = false;

    void pushField() {
      final value = buf.toString();
      buf.clear();
      row.add(fieldQuoted || !trimUnquoted ? value : value.trim());
      fieldQuoted = false;
    }

    void pushRow() {
      pushField();
      if (preserveEmptyRows || row.any((v) => v.isNotEmpty)) {
        rows.add(row);
      }
      row = <String>[];
      sawContent = false;
    }

    for (var i = 0; i < raw.length; i++) {
      if (maxRows != null && rows.length >= maxRows) break;
      final ch = raw[i];
      if (ch == '"') {
        fieldQuoted = true;
        sawContent = true;
        if (inQuotes && i + 1 < raw.length && raw[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == delimiter && !inQuotes) {
        pushField();
        sawContent = true;
      } else if ((ch == _lf || ch == _cr) && !inQuotes) {
        if (ch == _cr && i + 1 < raw.length && raw[i + 1] == _lf) i++;
        pushRow();
      } else {
        buf.write(ch);
        sawContent = true;
      }
    }
    if (sawContent || row.isNotEmpty || fieldQuoted) {
      pushRow();
    }
    return rows;
  }

  /// Encodes [rows] with [delimiter]. Fields containing the delimiter, a
  /// quote, a newline, or leading/trailing whitespace are quoted (internal
  /// quotes doubled) so whitespace survives unquoted-field trimming by
  /// other tools. Every row is newline-terminated.
  static String encode(List<List<String>> rows, {required String delimiter}) {
    final out = StringBuffer();
    for (var r = 0; r < rows.length; r++) {
      final line = StringBuffer();
      final row = rows[r];
      for (var c = 0; c < row.length; c++) {
        if (c > 0) line.write(delimiter);
        line.write(_encodeField(row[c], delimiter));
      }
      out.writeln(line.toString());
    }
    return out.toString();
  }

  static String _encodeField(String value, String delimiter) {
    var needsQuote = value.contains(delimiter) || value.contains('"');
    if (!needsQuote) {
      for (final code in value.codeUnits) {
        if (code == 10 || code == 13) {
          needsQuote = true;
          break;
        }
      }
    }
    if (!needsQuote && value != value.trim()) needsQuote = true;
    if (!needsQuote) return value;
    return '"${value.replaceAll('"', '""')}"';
  }
}
