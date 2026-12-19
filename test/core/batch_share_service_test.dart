import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/services/batch_share_service.dart';
import 'package:makaw/features/documents/data/services/archive_service.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('makaw_batch_share_test_');
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  test('existingPaths dedupes, trims and drops missing entries', () {
    final a = File(p.join(temp.path, 'a.txt'))..writeAsStringSync('a');
    final missing = p.join(temp.path, 'missing.txt');
    expect(
      BatchShareService.existingPaths([
        a.path,
        ' ${a.path} ',
        missing,
        '',
      ]),
      [a.path],
    );
  });

  test('filesForDirectShare keeps files and excludes folders', () {
    final file = File(p.join(temp.path, 'photo.jpg'))..writeAsStringSync('x');
    final dir = Directory(p.join(temp.path, 'album'))..createSync();
    expect(
      BatchShareService.filesForDirectShare([file.path, dir.path]),
      [file.path],
    );
  });

  test('pathsToClipboardText joins paths with newlines', () {
    expect(
      BatchShareService.pathsToClipboardText(['/a/one', '/b/two']),
      '/a/one\n/b/two',
    );
  });

  test('createZipBundle zips files and folders into one archive', () async {
    final file = File(p.join(temp.path, 'note.txt'))
      ..writeAsStringSync('hello');
    final folder = Directory(p.join(temp.path, 'album'))..createSync();
    File(p.join(folder.path, 'track.mp3')).writeAsStringSync('audio');
    final outDir = Directory(p.join(temp.path, 'out'))..createSync();

    final zipPath = await BatchShareService.createZipBundle(
      sourcePaths: [file.path, folder.path],
      prefix: 'makaw_test',
      outputDirectory: outDir.path,
    );

    expect(zipPath, isNotNull);
    expect(File(zipPath!).existsSync(), isTrue);
    expect(p.basename(zipPath), startsWith('makaw_test_'));
    final entries = await ArchiveService.inspectArchive(zipPath);
    final names = entries.map((e) => e.name.replaceAll('\\', '/')).toList();
    expect(names, contains('note.txt'));
    expect(names.any((n) => n.endsWith('album/track.mp3')), isTrue);
  });

  test('createZipBundle returns null when no sources exist', () async {
    final zipPath = await BatchShareService.createZipBundle(
      sourcePaths: [p.join(temp.path, 'nope.txt')],
      outputDirectory: temp.path,
    );
    expect(zipPath, isNull);
  });
}
