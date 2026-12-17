import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:banba_pdf/documents/doc_model.dart';
import 'package:banba_pdf/documents/document_loader.dart';
import 'package:banba_pdf/documents/office_parsers.dart';
import 'package:banba_pdf/documents/text_parsers.dart';
import 'package:banba_pdf/models/doc_entry.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List zip(Map<String, String> files) {
  final archive = Archive();
  files.forEach(
    (name, content) =>
        archive.addFile(ArchiveFile.bytes(name, utf8.encode(content))),
  );
  return ZipEncoder().encodeBytes(archive);
}

List<TextBlock> texts(ParsedDocument d) =>
    d.blocks.whereType<TextBlock>().toList();

void main() {
  test('docKindOf reconnaît les extensions', () {
    expect(docKindOf('a.PDF'), DocKind.pdf);
    expect(docKindOf('notes.md'), DocKind.markdown);
    expect(docKindOf('x.docx'), DocKind.word);
    expect(docKindOf('x.xlsx'), DocKind.excel);
    expect(docKindOf('x.pptx'), DocKind.powerpoint);
    expect(docKindOf('x.xls'), DocKind.excelLegacy);
    expect(docKindOf('x.csv'), DocKind.csv);
    expect(docKindOf('x.doc'), isNull);
  });

  test('texte brut : une ligne par bloc, encodages', () {
    final d = parsePlainText('a\r\nb\n\nc\n');
    expect(d.blocks.map((b) => b.plainText), ['a', 'b', '', 'c']);
    expect(
      decodeText(Uint8List.fromList([0xEF, 0xBB, 0xBF, 0x68, 0xC3, 0xA9])),
      'hé',
    );
    expect(decodeText(Uint8List.fromList([0x68, 0xE9])), 'hé'); // Latin-1
  });

  test('markdown : titres, styles, listes, code, tableau', () {
    final d = parseMarkdown('''
# Titre
Du **gras** et de l'*italique* avec un [lien](https://x.y).

- un
- deux
  1. sous

```
code 1
code 2
```

| A | B |
|---|---|
| 1 | 2 |
''');
    final t = texts(d);
    expect(t.first.headingLevel, 1);
    expect(t.first.plainText, 'Titre');
    final para = t[1];
    expect(para.spans.firstWhere((s) => s.text == 'gras').bold, isTrue);
    expect(para.spans.firstWhere((s) => s.text == 'italique').italic, isTrue);
    expect(para.spans.firstWhere((s) => s.text == 'lien').link, 'https://x.y');
    final items = t.where((b) => b.bullet != null).toList();
    expect(items.map((b) => (b.bullet, b.plainText, b.indent)), [
      ('•', 'un', 1),
      ('•', 'deux', 1),
      ('1.', 'sous', 2),
    ]);
    expect(t.where((b) => b.monospace).map((b) => b.plainText), [
      'code 1',
      'code 2',
    ]);
    final table = d.blocks.whereType<TableBlock>().single;
    expect(table.rows, [
      ['A', 'B'],
      ['1', '2'],
    ]);
    expect(table.firstRowIsHeader, isTrue);
  });

  test('docx : titres, gras, listes numérotées, tableau', () {
    const w =
        'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"';
    final bytes = zip({
      'word/document.xml': '''<w:document $w><w:body>
<w:p><w:pPr><w:pStyle w:val="Titre1"/></w:pPr><w:r><w:t>Chapitre</w:t></w:r></w:p>
<w:p><w:r><w:t xml:space="preserve">Texte </w:t></w:r><w:r><w:rPr><w:b/></w:rPr><w:t>important</w:t></w:r><w:r><w:rPr><w:b w:val="0"/></w:rPr><w:t>.</w:t></w:r></w:p>
<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>premier</w:t></w:r></w:p>
<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>second</w:t></w:r></w:p>
<w:tbl><w:tr><w:tc><w:p><w:r><w:t>A1</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>B1</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
</w:body></w:document>''',
      'word/styles.xml':
          '''<w:styles $w><w:style w:styleId="Titre1"><w:name w:val="heading 1"/></w:style></w:styles>''',
      'word/numbering.xml': '''<w:numbering $w>
<w:abstractNum w:abstractNumId="7"><w:lvl w:ilvl="0"><w:numFmt w:val="decimal"/></w:lvl></w:abstractNum>
<w:num w:numId="1"><w:abstractNumId w:val="7"/></w:num></w:numbering>''',
    });
    final d = parseDocx(bytes);
    final t = texts(d);
    expect(t[0].headingLevel, 1);
    expect(t[0].plainText, 'Chapitre');
    expect(t[1].plainText, 'Texte important.');
    expect(t[1].spans.firstWhere((s) => s.text == 'important').bold, isTrue);
    expect(t[1].spans.last.bold, isFalse);
    expect(t[2].bullet, '1.');
    expect(t[3].bullet, '2.');
    expect(d.blocks.whereType<TableBlock>().single.rows, [
      ['A1', 'B1'],
    ]);
  });

  test('pptx : diapositives dans l\'ordre, titre et puces', () {
    const ns =
        'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';
    String slide(String title, String body) =>
        '''<p:sld $ns><p:cSld><p:spTree>
<p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>$title</a:t></a:r></a:p></p:txBody></p:sp>
<p:sp><p:nvSpPr><p:nvPr><p:ph idx="1"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:rPr b="1"/><a:t>$body</a:t></a:r></a:p></p:txBody></p:sp>
</p:spTree></p:cSld></p:sld>''';
    final bytes = zip({
      'ppt/presentation.xml':
          '<p:presentation $ns><p:sldIdLst><p:sldId id="257" r:id="rId3"/><p:sldId id="256" r:id="rId2"/></p:sldIdLst></p:presentation>',
      'ppt/_rels/presentation.xml.rels':
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId2" Target="slides/slide1.xml"/><Relationship Id="rId3" Target="slides/slide2.xml"/></Relationships>',
      'ppt/slides/slide1.xml': slide('Second', 'b'),
      'ppt/slides/slide2.xml': slide('Premier', 'a'),
    });
    final d = parsePptx(bytes);
    expect(d.blocks.map((b) => b.plainText).toList(), [
      'Diapositive 1',
      'Premier',
      'a',
      'Diapositive 2',
      'Second',
      'b',
    ]);
    final t = texts(d);
    expect(t[0].headingLevel, 2);
    expect(t[1].bullet, '•');
    expect(t[1].spans.single.bold, isTrue);
  });
}
