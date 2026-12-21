import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/viewer/data/services/delimited_sheet_codec.dart';

final String _nl = String.fromCharCode(10);
final String _tab = String.fromCharCode(9);
final String _cr = String.fromCharCode(13);

String _lines(List<String> lines) {
  final b = StringBuffer();
  for (final line in lines) {
    b.writeln(line);
  }
  return b.toString();
}

void main() {
  group('DelimitedSheetCodec.decode (lossless defaults)', () {
    test('parses simple CSV with or without trailing newline', () {
      expect(
        DelimitedSheetCodec.decode(_lines(['a,b', '1,2']), delimiter: ','),
        [
          ['a', 'b'],
          ['1', '2'],
        ],
      );
      expect(
        DelimitedSheetCodec.decode('a,b${_nl}1,2', delimiter: ','),
        [
          ['a', 'b'],
          ['1', '2'],
        ],
      );
    });

    test('handles quoted commas and doubled quotes', () {
      final raw = '"a,b","say ${'"'}${'"'}hi${'"'}${'"'}"$_nl';
      expect(
        DelimitedSheetCodec.decode(raw, delimiter: ','),
        [
          ['a,b', 'say "hi"'],
        ],
      );
    });

    test('keeps embedded newlines inside quoted fields', () {
      final raw = '"Line1${_nl}Line2",x$_nl';
      expect(
        DelimitedSheetCodec.decode(raw, delimiter: ','),
        [
          ['Line1${_nl}Line2', 'x'],
        ],
      );
    });

    test('preserves empty rows and sparse cells', () {
      final raw = _lines(['a,,c', '', 'x,']);
      expect(
        DelimitedSheetCodec.decode(raw, delimiter: ','),
        [
          ['a', '', 'c'],
          [''],
          ['x', ''],
        ],
      );
    });

    test('preserves whitespace verbatim by default', () {
      final raw = '"  Alpha  ",  spaced  $_nl';
      expect(
        DelimitedSheetCodec.decode(raw, delimiter: ','),
        [
          ['  Alpha  ', '  spaced  '],
        ],
      );
    });

    test('empty input decodes to no rows', () {
      expect(DelimitedSheetCodec.decode('', delimiter: ','), isEmpty);
    });

    test('CRLF line endings parse as row breaks', () {
      final raw = 'a,b$_cr$_nl' '1,2$_cr$_nl';
      expect(
        DelimitedSheetCodec.decode(raw, delimiter: ','),
        [
          ['a', 'b'],
          ['1', '2'],
        ],
      );
    });
  });

  group('DelimitedSheetCodec.decode (viewer compatibility mode)', () {
    test('drops empty rows and trims unquoted padding only', () {
      final viewerRaw = 'Item,Note$_nl'
          '"  Alpha  ","Line1${_nl}Line2"$_nl'
          'Beta,  spaced  $_nl';
      expect(
        DelimitedSheetCodec.decode(
          viewerRaw,
          delimiter: ',',
          preserveEmptyRows: false,
          trimUnquoted: true,
          maxRows: 15000,
        ),
        [
          ['Item', 'Note'],
          ['  Alpha  ', 'Line1${_nl}Line2'],
          ['Beta', 'spaced'],
        ],
      );
    });

    test('fully blank lines vanish in viewer mode', () {
      final raw = _lines(['a', '', 'b']);
      expect(
        DelimitedSheetCodec.decode(
          raw,
          delimiter: ',',
          preserveEmptyRows: false,
          trimUnquoted: true,
        ),
        [
          ['a'],
          ['b'],
        ],
      );
    });
  });

  group('DelimitedSheetCodec.encode', () {
    test('quotes fields that need it and doubles internal quotes', () {
      final encoded = DelimitedSheetCodec.encode(
        [
          ['a,b', 'say "hi"', ' lead', 'Line1${_nl}Line2', 'plain'],
        ],
        delimiter: ',',
      );
      expect(
        encoded,
        _lines(['"a,b","say ""hi"""," lead","Line1${_nl}Line2",plain']),
      );
    });

    test('round-trips a tricky matrix losslessly', () {
      final matrix = <List<String>>[
        ['Name', 'Note', ''],
        ['  padded  ', 'with,comma', 'say "hi"'],
        ['multi${_nl}line', '', 'tail'],
        ['', '', ''],
      ];
      final encoded = DelimitedSheetCodec.encode(matrix, delimiter: ',');
      expect(DelimitedSheetCodec.decode(encoded, delimiter: ','), matrix);
    });

    test('TSV round-trip keeps commas literal and tabs quoted', () {
      final matrix = <List<String>>[
        ['a,b', 'c${_tab}d'],
      ];
      final encoded = DelimitedSheetCodec.encode(matrix, delimiter: _tab);
      expect(DelimitedSheetCodec.decode(encoded, delimiter: _tab), matrix);
      expect(encoded, contains('"c${_tab}d"'));
    });
  });

  group('DelimitedSheetCodec.detectDelimiter', () {
    test('detects comma, semicolon, and tab samples', () {
      expect(
        DelimitedSheetCodec.detectDelimiter(_lines(['a,b,c', '1,2,3'])),
        ',',
      );
      expect(
        DelimitedSheetCodec.detectDelimiter(_lines(['a;b;c', '1;2;3'])),
        ';',
      );
      expect(
        DelimitedSheetCodec.detectDelimiter(
          'a${_tab}b${_tab}c$_nl' '1${_tab}2${_tab}3$_nl',
        ),
        _tab,
      );
    });
  });
}
