import 'package:xml/xml.dart';

final class XlsxWorksheetReadError implements Exception {
  const XlsxWorksheetReadError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Builds the bounded row backing for the mobile grid. Keep one decoder per
/// workbook so many individually small sheets cannot bypass the grid budget.
final class XlsxWorksheetRows {
  static const maxRows = 10000;
  static const maxColumns = 120;
  static const maxWorkbookRowSlots = 50000;
  static const maxWorkbookCellSlots = 150000;
  static const _transitional =
      'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  static const _strict = 'http://purl.oclc.org/ooxml/spreadsheetml/main';
  static final _rowPattern = RegExp(r'^[1-9][0-9]{0,6}$');
  static final _addressPattern = RegExp(r'^([A-Za-z]{1,3})([1-9][0-9]{0,6})$');

  static const invalid = XlsxWorksheetReadError(
    'This workbook has invalid worksheet data or cell addresses. '
    'Open it in a spreadsheet app or export a readable copy.',
  );
  static const tooLarge = XlsxWorksheetReadError(
    'This workbook exceeds Makaw’s spreadsheet preview limits. '
    'Open it in a spreadsheet app or export a smaller range.',
  );

  int _rowSlots = 0;
  int _cellSlots = 0;

  List<List<String>> read(String xml, List<String> sharedStrings) {
    final XmlDocument document;
    try {
      document = XmlDocument.parse(xml);
    } on XmlException {
      throw invalid;
    }
    final root = document.childElements.singleOrNull;
    final ns = root?.namespaceUri;
    if (document.doctypeElement != null ||
        root?.name.local != 'worksheet' ||
        (ns != _transitional && ns != _strict)) {
      throw invalid;
    }
    final data = _children(root!, 'sheetData', ns!).singleOrNull;
    if (data == null) throw invalid;

    final rows = <List<String>>[];
    var cellsAdded = 0;
    for (final row in _children(data, 'row', ns)) {
      final rawRow = row.getAttribute('r');
      int? rowIndex;
      if (rawRow != null) {
        final match = _rowPattern.firstMatch(rawRow);
        if (match == null || match.end != rawRow.length) throw invalid;
        rowIndex = int.parse(rawRow);
        _checkRow(rowIndex, rows.length);
      }
      final cells = _children(row, 'c', ns).take(maxColumns + 1).toList();
      if (cells.length > maxColumns) throw tooLarge;
      // The row number is optional in OOXML. An explicit cell address is more
      // precise than the next implicit row when there is a gap.
      if (rowIndex == null) {
        final referenced = cells
            .map((cell) => cell.getAttribute('r'))
            .whereType<String>()
            .firstOrNull;
        rowIndex = referenced == null
            ? rows.length + 1
            : _address(referenced).$1;
        _checkRow(rowIndex, rows.length);
      }
      if (_rowSlots + rowIndex > maxWorkbookRowSlots) throw tooLarge;

      final sparse = <int, String>{};
      var column = 0;
      for (final cell in cells) {
        var next = column + 1;
        final reference = cell.getAttribute('r');
        if (reference != null) {
          final (addressRow, addressColumn) = _address(reference);
          if (addressRow != rowIndex || addressColumn <= column) throw invalid;
          next = addressColumn;
        }
        if (next > maxColumns) throw tooLarge;
        column = next;
        sparse[column] = _readValue(cell, ns, sharedStrings);
      }
      cellsAdded += column;
      if (_cellSlots + cellsAdded > maxWorkbookCellSlots) throw tooLarge;
      while (rows.length < rowIndex - 1) {
        rows.add(const []);
      }
      rows.add(
        List<String>.generate(
          column,
          (index) => sparse[index + 1] ?? '',
          growable: false,
        ),
      );
    }
    _rowSlots += rows.length;
    _cellSlots += cellsAdded;
    return rows;
  }

  static Iterable<XmlElement> _children(
    XmlElement element,
    String name,
    String ns,
  ) => element.childElements.where(
    (node) => node.name.local == name && node.namespaceUri == ns,
  );

  static void _checkRow(int row, int previous) {
    if (row <= previous || row > 1048576) throw invalid;
    if (row > maxRows) throw tooLarge;
  }

  static (int, int) _address(String reference) {
    final match = _addressPattern.firstMatch(reference);
    if (match == null || match.end != reference.length) throw invalid;
    var column = 0;
    for (final letter in match[1]!.toUpperCase().codeUnits) {
      column = column * 26 + letter - 64;
    }
    final row = int.parse(match[2]!);
    if (row > 1048576 || column > 16384) throw invalid;
    return (row, column);
  }

  static String _readValue(XmlElement cell, String ns, List<String> shared) {
    final value = _children(cell, 'v', ns).firstOrNull?.innerText.trim() ?? '';
    switch (cell.getAttribute('t')) {
      case 's':
        final index = int.tryParse(value);
        if (index == null || index < 0 || index >= shared.length) throw invalid;
        return shared[index];
      case 'inlineStr':
        final inline = _children(cell, 'is', ns).firstOrNull;
        if (inline == null) return '';
        return inline.childElements
            .where((node) => node.namespaceUri == ns)
            .map(
              (node) => switch (node.name.local) {
                't' => node.innerText,
                'r' => _children(node, 't', ns).firstOrNull?.innerText ?? '',
                _ => '',
              },
            )
            .join();
      case 'b':
        return switch (value) {
          '1' || 'true' => 'TRUE',
          '0' || 'false' => 'FALSE',
          '' => '',
          _ => throw invalid,
        };
      default:
        // Formula expressions are not executed. Only an existing value is read.
        return value;
    }
  }
}
