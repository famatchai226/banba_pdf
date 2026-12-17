import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Fichiers d'exemple générés pour les tests (unitaires et sur appareil).

Uint8List zipFiles(Map<String, String> files) {
  final archive = Archive();
  files.forEach(
    (name, content) =>
        archive.addFile(ArchiveFile.bytes(name, utf8.encode(content))),
  );
  return ZipEncoder().encodeBytes(archive);
}

String _colName(int index) {
  var n = index + 1;
  final chars = <int>[];
  while (n > 0) {
    chars.add(65 + (n - 1) % 26);
    n = (n - 1) ~/ 26;
  }
  return String.fromCharCodes(chars.reversed);
}

const _ssNs =
    'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

/// Classeur avec une grande feuille [rows] × [cols] et une petite feuille.
Uint8List bigXlsx({int rows = 20000, int cols = 30}) {
  final big = StringBuffer();
  for (var r = 1; r <= rows; r++) {
    big.write('<row r="$r">');
    for (var c = 0; c < cols; c++) {
      if (r == 1) {
        big.write(
          '<c r="${_colName(c)}$r" t="inlineStr"><is><t>Colonne $c</t></is></c>',
        );
      } else {
        big.write('<c r="${_colName(c)}$r"><v>${r * 10 + c}</v></c>');
      }
    }
    big.write('</row>');
  }
  return zipFiles({
    'xl/workbook.xml':
        '<workbook $_ssNs><sheets>'
        '<sheet name="Grande" sheetId="1" r:id="rId1"/>'
        '<sheet name="Petite" sheetId="2" r:id="rId2"/></sheets></workbook>',
    'xl/_rels/workbook.xml.rels':
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Target="worksheets/sheet1.xml"/>'
        '<Relationship Id="rId2" Target="worksheets/sheet2.xml"/></Relationships>',
    'xl/worksheets/sheet1.xml':
        '<worksheet $_ssNs><sheetData>$big</sheetData></worksheet>',
    'xl/worksheets/sheet2.xml':
        '<worksheet $_ssNs><sheetData>'
        '<row r="1"><c r="A1" t="inlineStr"><is><t>Aiguille</t></is></c></row>'
        '</sheetData></worksheet>',
  });
}

Uint8List sampleDocx({int paragraphs = 400}) {
  const w =
      'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"';
  final body = StringBuffer(
    '<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Rapport Banba</w:t></w:r></w:p>',
  );
  for (var i = 1; i <= paragraphs; i++) {
    body.write(
      '<w:p><w:r><w:t xml:space="preserve">Paragraphe $i : </w:t></w:r>'
      '<w:r><w:rPr><w:b/></w:rPr><w:t>texte important</w:t></w:r></w:p>',
    );
  }
  body.write('<w:p><w:r><w:t>Fin du document zèbre</w:t></w:r></w:p>');
  return zipFiles({
    'word/document.xml': '<w:document $w><w:body>$body</w:body></w:document>',
    'word/styles.xml':
        '<w:styles $w><w:style w:styleId="Heading1"><w:name w:val="heading 1"/></w:style></w:styles>',
  });
}

String sampleMarkdown() => [
  '# Notes Banba',
  for (var i = 1; i <= 300; i++) '- élément **$i** avec `code`',
  '',
  '| A | B |',
  '|---|---|',
  '| 1 | 2 |',
  '',
  'Dernière ligne zèbre.',
].join('\n');

String sampleCsv({int rows = 5000}) => [
  'nom;ville;montant',
  for (var i = 1; i <= rows; i++) '"Client $i";Ville ${i % 50};${i * 3},5',
  '"Dernier, client";Zèbreville;1',
].join('\n');

/// PDF simple de [pages] pages contenant du texte (police Helvetica).
Uint8List samplePdf({int pages = 5, String word = 'Banba'}) {
  final objects = <String>[];
  // 1 : catalogue, 2 : pages, 3 : police, puis (page, contenu) par page.
  final kids = [for (var i = 0; i < pages; i++) '${4 + i * 2} 0 R'].join(' ');
  objects.add('<< /Type /Catalog /Pages 2 0 R >>');
  objects.add('<< /Type /Pages /Kids [$kids] /Count $pages >>');
  objects.add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  for (var i = 0; i < pages; i++) {
    final text = 'BT /F1 28 Tf 72 700 Td (Page ${i + 1} $word) Tj ET';
    objects.add(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
      '/Resources << /Font << /F1 3 0 R >> >> /Contents ${5 + i * 2} 0 R >>',
    );
    objects.add('<< /Length ${text.length} >>\nstream\n$text\nendstream');
  }
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final o in offsets) {
    out.write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return Uint8List.fromList(latin1.encode(out.toString()));
}
