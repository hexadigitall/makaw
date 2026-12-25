"""Writable synthetic fixture copies only; never depend on a user document or Office."""
import json
import shutil
import sys
from hashlib import sha256
from pathlib import Path
from xml.sax.saxutils import escape
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

WORD = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
OPC = 'http://schemas.openxmlformats.org/package/2006/relationships'
WORD_TYPE = 'application/vnd.openxmlformats-officedocument.wordprocessingml.'


def p(text, style=None):
    properties = f'<w:pPr><w:pStyle w:val="{style}"/></w:pPr>' if style else ''
    return f'<w:p>{properties}<w:r><w:t xml:space="preserve">{escape(text)}</w:t></w:r></w:p>'


def row(*values, header=False):
    properties = '<w:trPr><w:tblHeader/></w:trPr>' if header else ''
    return '<w:tr>' + properties + ''.join(f'<w:tc>{p(text)}</w:tc>' for text in values) + '</w:tr>'


def docx(target, body, *, raw=False):
    xml = body if raw else f'<w:document xmlns:w="{WORD}"><w:body>{body}<w:sectPr/></w:body></w:document>'
    types = f'''<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="/word/document.xml" ContentType="{WORD_TYPE}document.main+xml"/>
        <Override PartName="/word/styles.xml" ContentType="{WORD_TYPE}styles+xml"/>
        </Types>'''
    styles = f'''<w:styles xmlns:w="{WORD}">
        <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:pPr><w:outlineLvl w:val="0"/></w:pPr></w:style>
        <w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:pPr><w:outlineLvl w:val="1"/></w:pPr></w:style>
        </w:styles>'''
    with ZipFile(target, 'x') as output:
        for name, content in (
            ('[Content_Types].xml', types),
            ('_rels/.rels', f'<Relationships xmlns="{OPC}"><Relationship Id="rId1" Type="{REL}/officeDocument" Target="word/document.xml"/></Relationships>'),
            ('word/document.xml', xml),
            ('word/styles.xml', styles),
            ('word/_rels/document.xml.rels', f'<Relationships xmlns="{OPC}"><Relationship Id="rId1" Type="{REL}/styles" Target="styles.xml"/></Relationships>'),
        ):
            output.writestr(ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0)), content.encode('utf-8'), compress_type=ZIP_DEFLATED)


def main(root):
    root = root.resolve(strict=True)
    if Path('D:/Makaw-QA') not in root.parents:
        raise SystemExit('Use only a new D: QA run.')
    directory = root / 'Office collection'
    directory.mkdir()
    table = ('<w:tbl><w:tblPr/><w:tblGrid><w:gridCol w:w="2200"/><w:gridCol w:w="2200"/></w:tblGrid>'
             + row('Part', 'Count', header=True) + row('Cobalt hinge', '42') + '</w:tbl>')
    field = directory / 'Field journal.docx'
    docx(field, p('Field notes', 'Heading1') + p('A real paragraph from the repair bay.')
         + p('Workshop inventory', 'Heading2') + p('Counts from the first inspection.') + table)
    updated = root / 'Replacement version.docx'
    docx(updated, p('Revised field notes', 'Heading1') + p('The old section and bookmark no longer apply.'))
    corrupt = directory / 'Broken.docx'
    docx(corrupt, f'<w:document xmlns:w="{WORD}"><w:body><w:p>', raw=True)
    alternate = root / 'Binder notes.docx'
    docx(alternate, p('Binder notes', 'Heading1') + p('A separate DOCX opened in the native picker.'))
    copies = {'missing': directory / 'Moved report.docx', 'denied': directory / 'Restricted report.docx'}
    for target in copies.values():
        shutil.copyfile(field, target)
    unsupported = {'legacy': directory / 'Earlier report.doc', 'provider': directory / 'Live sheet.gsheet', 'private': directory / 'password-notes.docx'}
    for target in unsupported.values():
        target.write_bytes(b'Synthetic QA fixture only; not readable DOCX.')
    paths = {'field': field, 'changed': updated, 'corrupt': corrupt, 'alternate': alternate, **copies, **unsupported}
    print(json.dumps({key: {'path': str(path), 'sha256': sha256(path.read_bytes()).hexdigest()} for key, path in paths.items()}))


if __name__ == '__main__':
    main(Path(sys.argv[1]))
