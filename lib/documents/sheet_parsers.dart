import 'dart:typed_data';

import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

import 'document_loader.dart' show decodeText;
import 'ooxml_utils.dart';
import 'sheet_model.dart';
import 'xls_parser.dart';

/// Erreur lisible par l'utilisateur lors de l'ouverture d'un tableur.
class SheetFormatException implements Exception {
  const SheetFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

const _oleSignature = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];

bool _startsWith(Uint8List b, List<int> sig) {
  if (b.length < sig.length) return false;
  for (var i = 0; i < sig.length; i++) {
    if (b[i] != sig[i]) return false;
  }
  return true;
}

/// Ouvre un tableur d'après son contenu réel (un « .xls » peut en fait être
/// un xlsx, un CSV ou un export texte ; un « .xlsx » chiffré est un OLE2).
Workbook parseSpreadsheet(Uint8List bytes, {required String fileName}) {
  if (bytes.isEmpty) return Workbook([Sheet('Feuille 1', const [])]);
  if (_startsWith(bytes, const [0x50, 0x4B])) return parseXlsx(bytes);
  if (_startsWith(bytes, _oleSignature)) return parseXls(bytes);
  return parseCsv(decodeText(bytes), sheetName: _baseName(fileName));
}

String _baseName(String name) {
  final slash = name.lastIndexOf('/');
  final n = slash >= 0 ? name.substring(slash + 1) : name;
  final dot = n.lastIndexOf('.');
  return dot > 0 ? n.substring(0, dot) : n;
}

// ------------------------------------------------------------------ CSV

/// CSV : séparateur détecté (, ; tabulation), guillemets et retours à la
/// ligne entre guillemets gérés.
Workbook parseCsv(String text, {String sheetName = 'Feuille 1'}) {
  final delimiter = _detectDelimiter(text);
  final builder = SheetBuilder(sheetName, maxRows: 200000, maxColumns: 500);
  var row = 0, col = 0;
  final field = StringBuffer();
  var inQuotes = false;
  var i = 0;
  final n = text.length;
  void endField() {
    builder.set(row, col, field.toString());
    field.clear();
    col++;
  }

  while (i < n) {
    final ch = text.codeUnitAt(i);
    if (inQuotes) {
      if (ch == 0x22) {
        if (i + 1 < n && text.codeUnitAt(i + 1) == 0x22) {
          field.writeCharCode(0x22);
          i += 2;
          continue;
        }
        inQuotes = false;
      } else {
        field.writeCharCode(ch);
      }
      i++;
      continue;
    }
    if (ch == 0x22 && field.isEmpty) {
      inQuotes = true;
    } else if (ch == delimiter) {
      endField();
    } else if (ch == 0x0A || ch == 0x0D) {
      endField();
      row++;
      col = 0;
      if (ch == 0x0D && i + 1 < n && text.codeUnitAt(i + 1) == 0x0A) i++;
    } else {
      field.writeCharCode(ch);
    }
    i++;
  }
  if (field.isNotEmpty || col > 0) endField();
  return Workbook([builder.build()]);
}

int _detectDelimiter(String text) {
  const candidates = [0x2C, 0x3B, 0x09]; // , ; \t
  final sample = text.length > 20000 ? text.substring(0, 20000) : text;
  final counts = {for (final c in candidates) c: 0};
  var inQuotes = false;
  var lines = 0;
  for (var i = 0; i < sample.length && lines < 20; i++) {
    final ch = sample.codeUnitAt(i);
    if (ch == 0x22) inQuotes = !inQuotes;
    if (inQuotes) continue;
    if (ch == 0x0A) lines++;
    if (counts.containsKey(ch)) counts[ch] = counts[ch]! + 1;
  }
  var best = 0x2C;
  for (final c in candidates) {
    if (counts[c]! > counts[best]!) best = c;
  }
  return best;
}

// ----------------------------------------------------------------- XLSX

/// .xlsx lu en flux (événements XML) : peu de mémoire, même pour de grosses feuilles.
Workbook parseXlsx(Uint8List bytes) {
  final OoxmlZip zip;
  try {
    zip = OoxmlZip(bytes);
  } catch (_) {
    throw const SheetFormatException('Fichier Excel endommagé ou illisible.');
  }
  const wbPath = 'xl/workbook.xml';
  final wb = zip.xml(wbPath);
  if (wb == null) {
    throw const SheetFormatException(
      'Ce fichier n\'est pas un classeur Excel valide.',
    );
  }
  final rels = zip.rels(wbPath);
  final date1904 = wb.rootElement.descendantElements.any(
    (e) =>
        e.localName == 'workbookPr' &&
        (xmlAttr(e, 'date1904') == '1' || xmlAttr(e, 'date1904') == 'true'),
  );

  final shared = _sharedStrings(zip.text('xl/sharedStrings.xml'));
  final styles = _cellStyles(zip.text('xl/styles.xml'));

  final sheets = <Sheet>[];
  for (final el in wb.rootElement.descendantElements) {
    if (el.localName != 'sheet') continue;
    final name = xmlAttr(el, 'name') ?? 'Feuille ${sheets.length + 1}';
    final relId = xmlRelId(el);
    final path = relId == null ? null : rels[relId];
    final xml = path == null ? null : zip.text(path);
    if (xml == null) {
      // Feuille de graphique ou absente.
      sheets.add(Sheet(name, const []));
      continue;
    }
    sheets.add(_parseSheet(xml, name, shared, styles, date1904));
  }
  if (sheets.isEmpty) {
    throw const SheetFormatException('Le classeur ne contient aucune feuille.');
  }
  return Workbook(sheets);
}

/// Chaînes partagées, lues avec [_XmlScanner] (beaucoup plus rapide que
/// le parseur XML générique sur les gros classeurs).
List<String> _sharedStrings(String? xml) {
  final out = <String>[];
  if (xml == null) return out;
  final sc = _XmlScanner(xml);
  final buf = StringBuffer();
  var inSi = false, phonetic = 0;
  while (sc.next()) {
    final name = sc.name;
    if (!sc.isEnd) {
      switch (name) {
        case 'si':
          buf.clear();
          if (sc.selfClosing) {
            out.add('');
          } else {
            inSi = true;
          }
        case 'rPh':
          if (!sc.selfClosing) phonetic++;
        case 't':
          if (inSi && phonetic == 0 && !sc.selfClosing) {
            buf.write(sc.text());
          }
      }
    } else {
      switch (name) {
        case 'si':
          out.add(buf.toString());
          inSi = false;
        case 'rPh':
          phonetic--;
      }
    }
  }
  return out;
}

/// Style numérique de chaque index de style de cellule (attribut s).
List<NumberStyle> _cellStyles(String? xml) {
  if (xml == null) return const [];
  final customFormats = <int, String>{};
  final styles = <NumberStyle>[];
  var inCellXfs = false;
  for (final e in parseEvents(xml)) {
    if (e is XmlStartElementEvent) {
      if (e.localName == 'numFmt') {
        final id = int.tryParse(_eventAttr(e, 'numFmtId') ?? '');
        final code = _eventAttr(e, 'formatCode');
        if (id != null && code != null) customFormats[id] = code;
      } else if (e.localName == 'cellXfs') {
        inCellXfs = !e.isSelfClosing;
      } else if (inCellXfs && e.localName == 'xf') {
        final id = int.tryParse(_eventAttr(e, 'numFmtId') ?? '') ?? 0;
        styles.add(numberStyleFor(id, customFormats[id]));
      }
    } else if (e is XmlEndElementEvent && e.localName == 'cellXfs') {
      inCellXfs = false;
    }
  }
  return styles;
}

String? _eventAttr(XmlStartElementEvent e, String local) {
  for (final a in e.attributes) {
    if (a.localName == local) return a.value;
  }
  return null;
}

Sheet _parseSheet(
  String xml,
  String name,
  List<String> shared,
  List<NumberStyle> styles,
  bool date1904,
) {
  final builder = SheetBuilder(name);
  final sc = _XmlScanner(xml);
  var row = -1, nextCol = 0;
  int? col;
  String? type;
  var style = 0;
  String value = '';
  final inline = StringBuffer();
  var inIs = false;

  void finishCell() {
    final c = col;
    if (c == null) return;
    String text;
    switch (type) {
      case 's':
        final i = int.tryParse(value);
        text = (i != null && i >= 0 && i < shared.length) ? shared[i] : '';
      case 'inlineStr':
        text = inline.toString();
      case 'b':
        text = value == '1' ? 'VRAI' : (value.isEmpty ? '' : 'FAUX');
      case 'str' || 'e':
        text = value;
      default:
        final n = double.tryParse(value);
        text = n == null
            ? value
            : formatNumber(
                n,
                style < styles.length ? styles[style] : NumberStyle.general,
                date1904: date1904,
              );
    }
    builder.set(row, c, text);
    col = null;
  }

  while (sc.next()) {
    final tag = sc.name;
    if (!sc.isEnd) {
      switch (tag) {
        case 'row':
          final r = int.tryParse(sc.attr('r') ?? '');
          row = r != null ? r - 1 : row + 1;
          nextCol = 0;
          if (row >= builder.maxRows) {
            builder.truncated = true;
            return builder.build();
          }
        case 'c':
          final ref = sc.attr('r');
          col = ref != null ? columnIndexOf(ref) : nextCol;
          nextCol = col! + 1;
          type = sc.attr('t');
          style = int.tryParse(sc.attr('s') ?? '') ?? 0;
          value = '';
          inline.clear();
          if (sc.selfClosing) col = null;
        case 'v':
          if (!sc.selfClosing) value = sc.text();
        case 'is':
          inIs = !sc.selfClosing;
        case 't':
          if (inIs && !sc.selfClosing) inline.write(sc.text());
      }
    } else {
      switch (tag) {
        case 'c':
          finishCell();
        case 'is':
          inIs = false;
        case 'sheetData':
          return builder.build();
      }
    }
  }
  return builder.build();
}

/// Lecteur XML minimal et rapide pour les parties de tableur : parcourt les
/// balises dans l'ordre, sans construire d'objets. Gère les préfixes
/// d'espace de noms, les commentaires, CDATA et les entités.
class _XmlScanner {
  _XmlScanner(this._s);

  final String _s;
  int _pos = 0;
  int _tagEnd = 0, _nameEnd = 0;
  late String name;
  bool isEnd = false;
  bool selfClosing = false;

  /// Passe à la balise suivante. Renvoie false à la fin du document.
  bool next() {
    final s = _s;
    while (true) {
      final lt = s.indexOf('<', _pos);
      if (lt < 0 || lt + 1 >= s.length) return false;
      final c1 = s.codeUnitAt(lt + 1);
      if (c1 == 0x21 /* ! */ || c1 == 0x3F /* ? */ ) {
        // Commentaire, CDATA isolé, déclaration : on saute.
        final endMark = s.startsWith('<!--', lt)
            ? '-->'
            : s.startsWith('<![CDATA[', lt)
            ? ']]>'
            : '>';
        final e = s.indexOf(endMark, lt);
        if (e < 0) return false;
        _pos = e + endMark.length;
        continue;
      }
      final gt = s.indexOf('>', lt);
      if (gt < 0) return false;
      isEnd = c1 == 0x2F;
      selfClosing = !isEnd && s.codeUnitAt(gt - 1) == 0x2F;
      var i = isEnd ? lt + 2 : lt + 1;
      final nameStart = i;
      var localStart = i;
      while (i < gt) {
        final c = s.codeUnitAt(i);
        if (c == 0x20 || c == 0x2F || c == 0x09 || c == 0x0A || c == 0x0D) {
          break;
        }
        if (c == 0x3A) localStart = i + 1; // préfixe « x: »
        i++;
      }
      name = localStart == nameStart
          ? s.substring(nameStart, i)
          : s.substring(localStart, i);
      _nameEnd = i;
      _tagEnd = gt;
      _pos = gt + 1;
      return true;
    }
  }

  /// Valeur d'un attribut (nom local) de la balise courante.
  String? attr(String local) {
    final s = _s;
    var i = _nameEnd;
    while (i < _tagEnd) {
      // Saute les espaces.
      while (i < _tagEnd && s.codeUnitAt(i) <= 0x20) {
        i++;
      }
      final eq = s.indexOf('=', i);
      if (eq < 0 || eq > _tagEnd) return null;
      var keyStart = i;
      for (var k = i; k < eq; k++) {
        if (s.codeUnitAt(k) == 0x3A) keyStart = k + 1;
      }
      var keyEnd = eq;
      while (keyEnd > keyStart && s.codeUnitAt(keyEnd - 1) <= 0x20) {
        keyEnd--;
      }
      var q = eq + 1;
      while (q < _tagEnd && s.codeUnitAt(q) <= 0x20) {
        q++;
      }
      if (q >= _tagEnd) return null;
      final quote = s.codeUnitAt(q);
      final close = s.indexOf(String.fromCharCode(quote), q + 1);
      if (close < 0) return null;
      if (keyEnd - keyStart == local.length && s.startsWith(local, keyStart)) {
        return _decode(s.substring(q + 1, close));
      }
      i = close + 1;
    }
    return null;
  }

  /// Texte jusqu'à la prochaine balise fermante (CDATA compris).
  String text() {
    final s = _s;
    final buf = StringBuffer();
    var i = _pos;
    while (true) {
      final lt = s.indexOf('<', i);
      if (lt < 0) {
        buf.write(_decode(s.substring(i)));
        _pos = s.length;
        break;
      }
      buf.write(_decode(s.substring(i, lt)));
      if (s.startsWith('<![CDATA[', lt)) {
        final e = s.indexOf(']]>', lt);
        if (e < 0) break;
        buf.write(s.substring(lt + 9, e));
        i = e + 3;
        continue;
      }
      _pos = lt;
      break;
    }
    return buf.toString();
  }

  static final _entity = RegExp(r'&(#x?[0-9a-fA-F]+|amp|lt|gt|quot|apos);');

  static String _decode(String t) {
    if (!t.contains('&')) return t;
    return t.replaceAllMapped(_entity, (m) {
      final e = m.group(1)!;
      switch (e) {
        case 'amp':
          return '&';
        case 'lt':
          return '<';
        case 'gt':
          return '>';
        case 'quot':
          return '"';
        case 'apos':
          return "'";
      }
      final code = e.startsWith('#x')
          ? int.tryParse(e.substring(2), radix: 16)
          : int.tryParse(e.substring(1));
      return code == null ? m.group(0)! : String.fromCharCode(code);
    });
  }
}
