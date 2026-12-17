import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:banba_pdf/documents/sheet_model.dart';
import 'package:banba_pdf/documents/sheet_parsers.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/sample_files.dart' show zipFiles;
import 'helpers/xls_builder.dart';

Uint8List zip(Map<String, String> files) {
  final archive = Archive();
  files.forEach(
    (name, content) =>
        archive.addFile(ArchiveFile.bytes(name, utf8.encode(content))),
  );
  return ZipEncoder().encodeBytes(archive);
}

const _ns =
    'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

Uint8List xlsx(
  Map<String, String> sheets, {
  String shared = '',
  String styles = '',
}) {
  final names = sheets.keys.toList();
  return zip({
    'xl/workbook.xml':
        '<workbook $_ns><sheets>'
        '${[for (var i = 0; i < names.length; i++) '<sheet name="${names[i]}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'].join()}'
        '</sheets></workbook>',
    'xl/_rels/workbook.xml.rels':
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '${[for (var i = 0; i < names.length; i++) '<Relationship Id="rId${i + 1}" Target="/xl/worksheets/sheet${i + 1}.xml"/>'].join()}'
        '</Relationships>',
    if (shared.isNotEmpty) 'xl/sharedStrings.xml': '<sst $_ns>$shared</sst>',
    if (styles.isNotEmpty)
      'xl/styles.xml': '<styleSheet $_ns>$styles</styleSheet>',
    for (var i = 0; i < names.length; i++)
      'xl/worksheets/sheet${i + 1}.xml':
          '<worksheet $_ns><sheetData>${sheets[names[i]]}</sheetData></worksheet>',
  });
}

void main() {
  group('CSV', () {
    test('virgules, guillemets, retours à la ligne', () {
      final wb = parseCsv(
        'nom,ville\n"Dupont, Jean","Paris\nCentre"\n"dit ""Jo""",Lyon\r\n',
      );
      final s = wb.sheets.single;
      expect(s.rows, [
        ['nom', 'ville'],
        ['Dupont, Jean', 'Paris\nCentre'],
        ['dit "Jo"', 'Lyon'],
      ]);
    });

    test('point-virgule détecté (export Excel français)', () {
      final s = parseCsv('a;b;c\n1,5;2;3\n').sheets.single;
      expect(s.rows[1], ['1,5', '2', '3']);
      expect(s.columnCount, 3);
    });

    test('lignes vides conservées, cellules vides', () {
      final s = parseCsv('x,,z\n\n1').sheets.single;
      expect(s.rowCount, 3);
      expect(s.cell(0, 1), '');
      expect(s.cell(0, 2), 'z');
      expect(s.cell(2, 0), '1');
    });
  });

  group('XLSX', () {
    test('chaînes partagées, texte en ligne, nombres, colonnes vides', () {
      final wb = xlsx(
        {
          'Ventes':
              '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="s"><v>1</v></c></row>'
              '<row r="3"><c r="A3" t="inlineStr"><is><t>Pomme</t></is></c>'
              '<c r="C3"><v>0.30000000000000004</v></c><c r="D3" t="b"><v>1</v></c></row>',
          'Vide': '',
        },
        shared:
            '<si><t>Produit</t></si><si><r><t>Pri</t></r><r><t>x</t></r>'
            '<rPh><t>ignoré</t></rPh></si>',
      );
      final w = parseXlsx(wb);
      expect(w.sheets.map((s) => s.name), ['Ventes', 'Vide']);
      final s = w.sheets.first;
      expect(s.rowCount, 3);
      expect(s.columnCount, 4);
      expect(s.cell(0, 0), 'Produit');
      expect(s.cell(0, 2), 'Prix');
      expect(s.cell(1, 0), '');
      expect(s.cell(2, 0), 'Pomme');
      expect(s.cell(2, 2), '0.3');
      expect(s.cell(2, 3), 'VRAI');
      expect(w.sheets[1].rowCount, 0);
    });

    test('dates, heures et pourcentages selon le style', () {
      final wb = xlsx(
        {
          'F':
              '<row r="1"><c r="A1" s="1"><v>45292</v></c><c r="B1" s="2"><v>0.5</v></c>'
              '<c r="C1" s="3"><v>45292.75</v></c><c r="D1" s="4"><v>0.125</v></c>'
              '<c r="E1" s="0"><v>45292</v></c></row>',
        },
        styles:
            '<numFmts count="1"><numFmt numFmtId="164" formatCode="dd/mm/yyyy\\ hh:mm"/></numFmts>'
            '<cellXfs count="5"><xf numFmtId="0"/><xf numFmtId="14"/><xf numFmtId="20"/>'
            '<xf numFmtId="164"/><xf numFmtId="10"/></cellXfs>',
      );
      final s = parseXlsx(wb).sheets.single;
      expect(s.cell(0, 0), '01/01/2024');
      expect(s.cell(0, 1), '12:00');
      expect(s.cell(0, 2), '01/01/2024 18:00');
      expect(s.cell(0, 3), '12.5 %');
      expect(s.cell(0, 4), '45292');
    });

    test('parseSpreadsheet reconnaît le contenu réel', () {
      final csvAsXls = Uint8List.fromList(utf8.encode('a\tb\n1\t2\n'));
      expect(
        parseSpreadsheet(csvAsXls, fileName: 'export.xls').sheets.single.rows,
        [
          ['a', 'b'],
          ['1', '2'],
        ],
      );
      final realXlsx = xlsx({'S': '<row r="1"><c r="A1"><v>7</v></c></row>'});
      expect(
        parseSpreadsheet(
          realXlsx,
          fileName: 'faux.xls',
        ).sheets.single.cell(0, 0),
        '7',
      );
    });

    test('grande feuille (20 000 × 30) lue rapidement', () {
      final rows = StringBuffer();
      for (var r = 1; r <= 20000; r++) {
        rows.write('<row r="$r">');
        for (var c = 0; c < 30; c++) {
          rows.write('<c r="${columnName(c)}$r"><v>${r * c}</v></c>');
        }
        rows.write('</row>');
      }
      final bytes = xlsx({'Big': rows.toString()});
      final sw = Stopwatch()..start();
      final s = parseXlsx(bytes).sheets.single;
      sw.stop();
      expect(s.rowCount, 20000);
      expect(s.cell(19999, 29), '${20000 * 29}');
      // ignore: avoid_print
      print('xlsx 20000×30 lu en ${sw.elapsedMilliseconds} ms');
      expect(sw.elapsed, lessThan(const Duration(seconds: 15)));
    });
  });

  test('xlsx : entités, préfixes d\'espace de noms, CDATA, commentaires', () {
    final bytes = zipFiles({
      'xl/workbook.xml':
          '<x:workbook xmlns:x="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
          '<x:sheets><x:sheet name="P &amp; L" sheetId="1" r:id="rId1"/></x:sheets></x:workbook>',
      'xl/_rels/workbook.xml.rels':
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>',
      'xl/sharedStrings.xml':
          '<?xml version="1.0"?><x:sst xmlns:x="ns"><!-- c -->'
          '<x:si><x:t>A &amp; B &lt;ok&gt; &#233;t&#xE9;</x:t></x:si><x:si/></x:sst>',
      'xl/worksheets/sheet1.xml':
          '<x:worksheet xmlns:x="ns"><x:sheetData>'
          '<x:row r="1"><x:c r="A1" t="s"><x:v>0</x:v></x:c><x:c r="B1" t="s"><x:v>1</x:v></x:c>'
          '<x:c r="C1" t="inlineStr"><x:is><x:t><![CDATA[<brut>]]></x:t></x:is></x:c>'
          '<x:c r = "D1" t=\'str\'><x:f>A1</x:f><x:v>calc</x:v></x:c></x:row>'
          '</x:sheetData></x:worksheet>',
    });
    final w = parseXlsx(bytes);
    expect(w.sheets.single.name, 'P & L');
    final s = w.sheets.single;
    expect(s.cell(0, 0), 'A & B <ok> été');
    expect(s.cell(0, 1), '');
    expect(s.cell(0, 2), '<brut>');
    expect(s.cell(0, 3), 'calc');
  });

  group('XLS (Excel 97-2003)', () {
    test('SST avec CONTINUE, NUMBER, RK, MULRK, date, formule, booléen', () {
      final w = parseSpreadsheet(buildXls(), fileName: 'vieux.xls');
      final s = w.sheets.single;
      expect(s.name, 'Données');
      expect(s.cell(0, 0), 'Nom');
      expect(s.cell(0, 1), 'abcdef');
      expect(s.cell(1, 0), '3.5');
      expect(s.cell(1, 1), '42');
      expect(s.cell(2, 0), '1.23');
      expect(s.cell(2, 1), '01/01/2024');
      expect(s.cell(3, 0), 'calc');
      expect(s.cell(3, 1), 'VRAI');
    });

    test('fichier OLE2 sans classeur : message clair', () {
      final bytes = buildXls();
      // Renomme le flux « Workbook » en « Xorkbook ».
      final dirOffset = 2 * 512 + 128;
      bytes[dirOffset] = 'X'.codeUnitAt(0);
      expect(
        () => parseSpreadsheet(bytes, fileName: 'x.xls'),
        throwsA(isA<SheetFormatException>()),
      );
    });
  });

  test('columnName / columnIndexOf', () {
    expect([0, 25, 26, 701, 702].map(columnName), [
      'A',
      'Z',
      'AA',
      'ZZ',
      'AAA',
    ]);
    expect(['A1', 'z9', 'AA10', 'ZZ1'].map(columnIndexOf), [0, 25, 26, 701]);
  });
}
