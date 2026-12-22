import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/documents/data/services/document_export_service.dart';

const _png1x1Base64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=';

Map<String, List<int>> _unzip(List<int> bytes) {
  final archive = ZipDecoder().decodeBytes(bytes);
  return {
    for (final f in archive.files.where((f) => f.isFile))
      f.name: f.content as List<int>,
  };
}

String _text(Map<String, List<int>> parts, String name) =>
    utf8.decode(parts[name]!);

String _md(List<String> lines) {
  final b = StringBuffer();
  for (final line in lines) {
    b.writeln(line);
  }
  return b.toString();
}

void main() {
  group('DocumentExportService.buildDocxBytes', () {
    test('produces a valid package with APA manuscript defaults', () {
      final markdown = _md([
        '# My Assignment',
        '',
        '## Methods',
        '',
        'Body text with **bold** and *italic* words.',
        '',
        '- First point',
        '- Second point',
        '',
        '1. Step one',
        '',
        '> Quoted line',
        '',
        '```',
        'code line',
        '```',
        '',
        r'See [the docs](https://example.org/docs).',
        '',
      ]);
      final bytes = DocumentExportService.buildDocxBytes(markdown: markdown);
      final parts = _unzip(bytes);

      expect(parts.keys, containsAll([
        '[Content_Types].xml',
        '_rels/.rels',
        'word/document.xml',
        'word/styles.xml',
        'word/numbering.xml',
        'word/header1.xml',
        'word/_rels/document.xml.rels',
      ]));

      final document = _text(parts, 'word/document.xml');
      expect(document, contains('w:val="Title"'));
      expect(document, contains('w:val="Heading2"'));
      expect(document, contains('w:val="ListParagraph"'));
      expect(document, contains('w:numId w:val="1"'));
      expect(document, contains('w:numId w:val="2"'));
      expect(document, contains('<w:b/>'));
      expect(document, contains('<w:i/>'));
      expect(document, contains('Consolas'));
      expect(document, contains('w:val="Quote"'));
      expect(document, contains('w:val="Code"'));
      expect(document.contains('**'), isFalse);
      // APA section: Letter with 1-inch margins (1440 twips).
      expect(document, contains('w:pgMar') );
      expect(document, contains('w:top="1440"'));
      expect(document, contains('w:pgSz w:w="12240" w:h="15840"'));

      final styles = _text(parts, 'word/styles.xml');
      expect(styles, contains('Times New Roman'));
      expect(styles, contains('w:firstLine="720"'));
      expect(styles, contains('w:line="480"'));
      expect(styles, contains('w:val="both"'));

      final header = _text(parts, 'word/header1.xml');
      expect(header, contains('MY ASSIGNMENT'));

      final rels = _text(parts, 'word/_rels/document.xml.rels');
      expect(rels, contains('https://example.org/docs'));
      expect(rels, contains('TargetMode="External"'));
      expect(document, contains('w:hyperlink r:id='));
    });

    test('embeds relative images into word/media', () {
      final root = Directory.systemTemp.createTempSync('makaw_export_img_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final pngBytes = base64Decode(_png1x1Base64);
      File('${root.path}${Platform.pathSeparator}pic.png')
          .writeAsBytesSync(pngBytes);

      final markdown = _md(['# T', '', '![Figure 1](pic.png)', '']);
      final bytes = DocumentExportService.buildDocxBytes(
        markdown: markdown,
        baseDir: root.path,
      );
      final parts = _unzip(bytes);

      expect(parts.keys, contains('word/media/image1.png'));
      expect(parts['word/media/image1.png'], pngBytes);
      expect(_text(parts, 'word/document.xml'), contains('Figure 1'));
      expect(
        _text(parts, '[Content_Types].xml'),
        contains('Extension="png"'),
      );
    });

    test('missing images fall back to alt text without failing', () {
      final markdown = _md(['# T', '', '![Missing chart](nope.png)', '']);
      final bytes = DocumentExportService.buildDocxBytes(markdown: markdown);
      final parts = _unzip(bytes);

      expect(
        parts.keys.where((k) => k.startsWith('word/media/')),
        isEmpty,
      );
      expect(_text(parts, 'word/document.xml'), contains('Missing chart'));
    });

    test('equation blocks keep their LaTeX source', () {
      final markdown = _md(['# T', '', r'$$', 'x^2 + y^2 = r^2', r'$$', '']);
      final bytes = DocumentExportService.buildDocxBytes(markdown: markdown);
      final document = _text(_unzip(bytes), 'word/document.xml');
      expect(document, contains('w:val="Equation"'));
      expect(document, contains('x^2 + y^2 = r^2'));
    });
  });

  group('DocumentExportService.buildHtml', () {
    test('renders semantic HTML with embedded images', () {
      final root = Directory.systemTemp.createTempSync('makaw_export_html_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      File('${root.path}${Platform.pathSeparator}pic.png')
          .writeAsBytesSync(base64Decode(_png1x1Base64));

      final markdown = _md([
        '# My Page',
        '',
        'Text with **bold** and [a link](https://example.org).',
        '',
        '```',
        'code <here>',
        '```',
        '',
        '![Figure 1](pic.png)',
        '',
      ]);
      final html = DocumentExportService.buildHtml(
        markdown: markdown,
        baseDir: root.path,
      );

      expect(html, startsWith('<!DOCTYPE html>'));
      expect(html, contains('<title>My Page</title>'));
      expect(html, contains('<h1 class="title">My Page</h1>'));
      expect(html, contains('<strong>bold</strong>'));
      expect(html, contains('<a href="https://example.org">a link</a>'));
      expect(html, contains('<pre>code &lt;here&gt;</pre>'));
      expect(html, contains('data:image/png;base64,'));
      expect(html, contains('alt="Figure 1"'));
    });

    test('escapes raw HTML in source text', () {
      final html = DocumentExportService.buildHtml(
        markdown: '# T\n\n<script>alert(1)</script>\n',
      );
      expect(html, contains('&lt;script&gt;'));
      expect(html.contains('<script>alert'), isFalse);
    });
  });

  group('APA front matter', () {
    final markdown = _md([
      '%title: Effects of Sleep on Memory',
      '%author: Jane Doe',
      '%institution: University of Example',
      '%course: PSY 101',
      '%date: December 2026',
      '',
      '# Effects of Sleep on Memory',
      '',
      'Body paragraph here.',
      '',
      '# References',
      '',
      'Doe, J. (2020). Sleep and memory. Journal of Rest.',
      '',
      'Smith, A. (2021). More sleep research.',
      '',
    ]);

    test('DOCX emits a title page, page break and hanging references', () {
      final bytes =
          DocumentExportService.buildDocxBytes(markdown: markdown);
      final parts = _unzip(bytes);
      final document = _text(parts, 'word/document.xml');
      final styles = _text(parts, 'word/styles.xml');

      expect(document, contains('w:val="TitlePage"'));
      expect(document, contains('Jane Doe'));
      expect(document, contains('University of Example'));
      expect(document, contains('w:type="page"'));
      expect(document, contains('<w:titlePg/>'));
      expect(document, contains('w:val="Reference"'));
      expect(styles, contains('w:hanging="360"'));
      expect(styles, contains('w:styleId="Reference"'));

      final header = _text(parts, 'word/header1.xml');
      expect(header, contains('EFFECTS OF SLEEP ON MEMORY'));
    });

    test('HTML emits a title-page block and reference classes', () {
      final html = DocumentExportService.buildHtml(markdown: markdown);
      expect(html, contains('class="title-page"'));
      expect(html, contains('Jane Doe'));
      expect(html, contains('class="reference"'));
      expect(html, contains('Sleep and memory. Journal of Rest.'));
      expect(html, contains('.title-page'));
    });

    test('without directives there is no title page or titlePg', () {
      final bytes = DocumentExportService.buildDocxBytes(
        markdown: '# Plain\n\nBody.\n',
      );
      final document = _text(_unzip(bytes), 'word/document.xml');
      expect(document.contains('<w:titlePg/>'), isFalse);
      expect(document.contains('w:type="page"'), isFalse);
    });
  });
}
