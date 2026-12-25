import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/viewer/data/services/document_to_html.dart';
import 'package:makaw/features/viewer/data/services/pptx_parser.dart';

Archive _zip(Map<String, List<int>> files) {
  final arc = Archive();
  files.forEach((name, bytes) => arc.addFile(ArchiveFile.bytes(name, bytes)));
  return arc;
}

List<int> _u(String s) => utf8.encode(s);

const _ns =
    'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

String _shape(String phType, String text) => '''
<p:sp><p:nvSpPr><p:nvPr><p:ph type="$phType"/></p:nvPr></p:nvSpPr>
<p:txBody><a:p><a:r><a:t>$text</a:t></a:r></a:p></p:txBody></p:sp>''';

void main() {
  group('PptxParser', () {
    test('presentation order, title placeholder, rels notes/images, tables', () {
      final archive = _zip({
        'ppt/presentation.xml': _u('''
<p:presentation $_ns><p:sldIdLst>
<p:sldId id="257" r:id="rId2"/><p:sldId id="256" r:id="rId1"/>
</p:sldIdLst></p:presentation>'''),
        'ppt/_rels/presentation.xml.rels': _u('''
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Target="slides/slide1.xml"/>
<Relationship Id="rId2" Target="slides/slide2.xml"/>
</Relationships>'''),
        'ppt/slides/slide1.xml': _u('''
<p:sld $_ns><p:cSld><p:spTree>
${_shape('body', 'Body first')}
${_shape('title', 'Real Title')}
<p:pic><p:blipFill><a:blip r:embed="rId5"/></p:blipFill></p:pic>
</p:spTree></p:cSld></p:sld>'''),
        'ppt/slides/_rels/slide1.xml.rels': _u('''
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId5" Target="../media/image1.png"/>
<Relationship Id="rId6" Target="../notesSlides/notesSlide7.xml"/>
</Relationships>'''),
        'ppt/notesSlides/notesSlide7.xml': _u('''
<p:notes $_ns><p:cSld><p:spTree>
${_shape('body', '7')}
${_shape('body', 'Speaker note for real title')}
</p:spTree></p:cSld></p:notes>'''),
        'ppt/media/image1.png': [1, 2, 3],
        'ppt/slides/slide2.xml': _u('''
<p:sld $_ns><p:cSld><p:spTree>
${_shape('body', 'Second slide body')}
<p:graphicFrame><a:graphic><a:graphicData><a:tbl>
<a:tr><a:tc><a:txBody><a:p><a:r><a:t>A1</a:t></a:r></a:p></a:txBody></a:tc>
<a:tc><a:txBody><a:p><a:r><a:t>B1</a:t></a:r></a:p></a:txBody></a:tc></a:tr>
<a:tr><a:tc><a:txBody><a:p><a:r><a:t>A2</a:t></a:r></a:p></a:txBody></a:tc>
<a:tc><a:txBody><a:p><a:r><a:t>B2</a:t></a:r></a:p></a:txBody></a:tc></a:tr>
</a:tbl></a:graphicData></a:graphic></p:graphicFrame>
</p:spTree></p:cSld></p:sld>'''),
      });

      final slides = PptxParser.parse(archive);
      expect(slides, hasLength(2));

      // Presentation order wins over file-name order: slide2.xml is first.
      expect(slides[0].index, 1);
      expect(slides[0].title, 'Second slide body');
      expect(slides[0].lines, contains('A1 | B1'));
      expect(slides[0].lines, contains('A2 | B2'));

      // Real title placeholder (second shape) is the title, notes resolve
      // through rels despite the mismatched notesSlide7 number, and the
      // embedded picture is attached.
      expect(slides[1].title, 'Real Title');
      expect(slides[1].lines, contains('Body first'));
      expect(slides[1].notes, contains('Speaker note for real title'));
      expect(slides[1].notes, isNot(contains(RegExp(r'(^|\n)7(\n|$)'))));
      expect(slides[1].imageBytes, [1, 2, 3]);
    });

    test('running header/footer chrome and repeated logo do not become titles', () {
      String slide(String heading, String body) => '''
<p:sld $_ns><p:cSld><p:spTree>
${_shape('body', 'ACME CORP - CONFIDENTIAL')}
${_shape('body', heading)}
${_shape('body', body)}
${_shape('body', '1')}
${_shape('body', 'First point')}
<p:pic><p:blipFill><a:blip r:embed="rId5"/></p:blipFill></p:pic>
</p:spTree></p:cSld></p:sld>''';
      final files = <String, List<int>>{
        'ppt/presentation.xml': _u('''
<p:presentation $_ns><p:sldIdLst>
<p:sldId id="256" r:id="rId1"/><p:sldId id="257" r:id="rId2"/><p:sldId id="258" r:id="rId3"/>
</p:sldIdLst></p:presentation>'''),
        'ppt/_rels/presentation.xml.rels': _u('''
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Target="slides/slide1.xml"/>
<Relationship Id="rId2" Target="slides/slide2.xml"/>
<Relationship Id="rId3" Target="slides/slide3.xml"/>
</Relationships>'''),
        'ppt/slides/slide1.xml': _u(slide('Alpha Heading', 'Alpha body')),
        'ppt/slides/slide2.xml': _u(slide('Beta Heading', 'Beta body').replaceAll(
          '</p:spTree>',
          '<p:pic><p:blipFill><a:blip r:embed="rId6"/></p:blipFill></p:pic></p:spTree>',
        )),
        'ppt/slides/slide3.xml': _u(slide('Gamma Heading', 'Gamma body')),
        'ppt/media/image1.png': [1, 2, 3],
        'ppt/media/shot2.png': [7, 7],
      };
      for (var i = 1; i <= 3; i++) {
        files['ppt/slides/_rels/slide$i.xml.rels'] = _u('''
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId5" Target="../media/image1.png"/>
${i == 2 ? '<Relationship Id="rId6" Target="../media/shot2.png"/>' : ''}
</Relationships>''');
      }
      final slides = PptxParser.parse(_zip(files));
      expect(slides.map((s) => s.title), ['Alpha Heading', 'Beta Heading', 'Gamma Heading']);
      for (final s in slides) {
        expect(s.lines, isNot(contains('ACME CORP - CONFIDENTIAL')));
        expect(s.lines, contains('1 First point'));
      }
      expect(slides[0].imageBytes, isNull, reason: 'repeated stock logo suppressed');
      expect(slides[1].imageBytes, [7, 7], reason: 'falls through logo to slide screenshot');
      expect(slides[2].imageBytes, isNull);
    });
  });

  group('DocumentToHtml native DOCX fallback', () {
    test('headings, bold runs, hyperlinks, tables, images', () {
      const png = [9, 9, 9];
      final files = <String, List<int>>{
        'word/document.xml': _u('''
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
 xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
 xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><w:body>
<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr>
<w:r><w:t>Native Heading</w:t></w:r></w:p>
<w:p><w:r><w:rPr><w:b/></w:rPr><w:t>BoldText</w:t></w:r>
<w:hyperlink r:id="rId1"><w:r><w:t>LinkText</w:t></w:r></w:hyperlink></w:p>
<w:tbl><w:tr>
<w:tc><w:p><w:r><w:t>C1</w:t></w:r></w:p></w:tc>
<w:tc><w:p><w:r><w:t>C2</w:t></w:r></w:p></w:tc>
</w:tr></w:tbl>
<w:p><w:r><w:drawing><a:blip r:embed="rId9"/></w:drawing></w:r></w:p>
</w:body></w:document>'''),
        'word/_rels/document.xml.rels': _u('''
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Target="https://example.org/x" TargetMode="External"/>
<Relationship Id="rId9" Target="media/image1.png"/>
</Relationships>'''),
        'word/media/image1.png': png,
      };
      final encoded = ZipEncoder().encode(_zip(files));

      final html = DocumentToHtml.docxToHtmlNative(encoded);
      expect(html, contains('<h1>Native Heading</h1>'));
      expect(html, contains('<strong>BoldText</strong>'));
      expect(html, contains('href="https://example.org/x"'));
      expect(html, contains('LinkText'));
      expect(html, contains('<table>'));
      expect(html, contains('C1'));
      expect(html, contains('C2'));
      expect(html, contains('data:image/png;base64,${base64Encode(png)}'));
    });

    test('numbered and bullet lists keep ul/ol structure from numbering.xml', () {
      final files = <String, List<int>>{
        'word/document.xml': _u('''
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
 xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:body>
<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr>
<w:r><w:t>First numbered</w:t></w:r></w:p>
<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr>
<w:r><w:t>Second numbered</w:t></w:r></w:p>
<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="2"/></w:numPr></w:pPr>
<w:r><w:t>Bullet item</w:t></w:r></w:p>
<w:p><w:r><w:t>Plain paragraph</w:t></w:r></w:p>
</w:body></w:document>'''),
        'word/numbering.xml': _u('''
<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
<w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:numFmt w:val="decimal"/></w:lvl></w:abstractNum>
<w:abstractNum w:abstractNumId="1"><w:lvl w:ilvl="0"><w:numFmt w:val="bullet"/></w:lvl></w:abstractNum>
<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>
<w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num>
</w:numbering>'''),
      };
      final encoded = ZipEncoder().encode(_zip(files));
      final html = DocumentToHtml.docxToHtmlNative(encoded);
      expect(html, contains('<ol>'));
      expect(html, contains('<li>First numbered</li>'));
      expect(html, contains('<li>Second numbered</li>'));
      expect(html, contains('</ol>'));
      expect(html, contains('<ul>'));
      expect(html, contains('<li>Bullet item</li>'));
      expect(html, contains('</ul>'));
      expect(html, contains('<p>Plain paragraph</p>'));
      expect(html.indexOf('</ol>'), lessThan(html.indexOf('<ul>')));
    });
  });
}
