import 'dart:convert';
import 'dart:io';

/// A local UTF-8 source file and the last revision read or saved by Studio.
/// This preflight does not promise atomic replacement or lock out other writers.
class StudioTextDocument {
  StudioTextDocument._(this.file, this._savedText, this._hasBom);

  static const _utf8Bom = [0xef, 0xbb, 0xbf];
  final File file;
  final bool _hasBom;
  String _savedText;

  String get savedText => _savedText;

  static StudioTextDocument open(File file) {
    final bytes = file.readAsBytesSync();
    final text = utf8.decode(bytes);
    if (text.contains('\u0000')) {
      throw const FormatException('Not an editable UTF-8 text file');
    }
    final hasBom =
        bytes.length >= 3 &&
        bytes[0] == _utf8Bom[0] &&
        bytes[1] == _utf8Bom[1] &&
        bytes[2] == _utf8Bom[2];
    return StudioTextDocument._(file, text, hasBom);
  }

  Future<void> save(String draft) async {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw FileSystemException(
        'Source is no longer a regular file',
        file.path,
      );
    }
    final previous = _encode(_savedText);
    final current = await file.readAsBytes();
    if (current.length != previous.length) throw const StudioRevisionConflict();
    for (var i = 0; i < current.length; i++) {
      if (current[i] != previous[i]) throw const StudioRevisionConflict();
    }
    await file.writeAsBytes(_encode(draft), flush: true);
    _savedText = draft;
  }

  List<int> _encode(String text) =>
      _hasBom ? [..._utf8Bom, ...utf8.encode(text)] : utf8.encode(text);
}

/// Refuse to overwrite a revision that Studio did not load or save.
class StudioRevisionConflict implements Exception {
  const StudioRevisionConflict();
}
