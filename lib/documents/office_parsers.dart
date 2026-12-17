import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'doc_model.dart';
import 'ooxml_utils.dart';

/// Lecture des formats Office Open XML (.docx, .pptx ; .xlsx : voir sheet_parsers.dart), qui sont des
/// archives ZIP contenant du XML. Seul le contenu (texte, styles simples,
/// listes, tableaux) est extrait : pas d'images ni de mise en page exacte.

Iterable<XmlElement> _kids(XmlElement e, String local) =>
    e.childElements.where((c) => c.localName == local);

XmlElement? _kid(XmlElement e, String local) {
  for (final c in e.childElements) {
    if (c.localName == local) return c;
  }
  return null;
}

Iterable<XmlElement> _desc(XmlElement e, String local) =>
    e.descendantElements.where((c) => c.localName == local);

/// Propriété booléenne Word/DrawingML : présente et différente de 0/false.
bool _onOff(XmlElement? props, String local) {
  final el = props == null ? null : _kid(props, local);
  if (el == null) return false;
  final v = xmlAttr(el, 'val');
  return v == null || !(v == '0' || v == 'false' || v == 'none');
}

/// Fusionne les morceaux consécutifs de même style.
List<DocSpan> _merge(List<DocSpan> spans) {
  final out = <DocSpan>[];
  for (final s in spans) {
    if (s.text.isEmpty) continue;
    final last = out.isEmpty ? null : out.last;
    if (last != null &&
        last.bold == s.bold &&
        last.italic == s.italic &&
        last.underline == s.underline &&
        last.strike == s.strike &&
        last.link == s.link) {
      out[out.length - 1] = DocSpan(
        last.text + s.text,
        bold: s.bold,
        italic: s.italic,
        underline: s.underline,
        strike: s.strike,
        link: s.link,
      );
    } else {
      out.add(s);
    }
  }
  return out;
}

// ---------------------------------------------------------------------- Word

ParsedDocument parseDocx(Uint8List bytes) {
  final zip = OoxmlZip(bytes);
  const main = 'word/document.xml';
  final doc = zip.xml(main);
  if (doc == null) throw const FormatException('Fichier Word invalide');
  final parser = _DocxParser(
    headingStyles: _docxHeadingStyles(zip.xml('word/styles.xml')),
    numbering: _DocxNumbering(zip.xml('word/numbering.xml')),
    links: zip.rels(main),
  );
  final body = _desc(doc.rootElement, 'body').firstOrNull;
  if (body != null) parser.container(body);
  return ParsedDocument(parser.out);
}

/// styleId → niveau de titre (d'après le nom du style : « heading 1 », « Title »).
Map<String, int> _docxHeadingStyles(XmlDocument? styles) {
  final map = <String, int>{};
  if (styles == null) return map;
  final heading = RegExp(
    r'^(heading|titre|título|überschrift)\s*(\d)$',
    caseSensitive: false,
  );
  for (final s in _desc(styles.rootElement, 'style')) {
    final id = xmlAttr(s, 'styleId');
    final nameEl = _kid(s, 'name');
    final name = (nameEl == null ? null : xmlAttr(nameEl, 'val'))?.trim() ?? '';
    if (id == null) continue;
    final m = heading.firstMatch(name) ?? heading.firstMatch(id);
    if (m != null) {
      map[id] = int.parse(m.group(2)!).clamp(1, 6);
    } else if (name.toLowerCase() == 'title' || id.toLowerCase() == 'title') {
      map[id] = 1;
    } else if (name.toLowerCase() == 'subtitle') {
      map[id] = 2;
    }
  }
  return map;
}

/// Numérotation des listes Word : puces ou numéros, avec compteurs.
class _DocxNumbering {
  _DocxNumbering(XmlDocument? doc) {
    if (doc == null) return;
    final abstractFormats = <String, Map<int, String>>{};
    for (final a in _desc(doc.rootElement, 'abstractNum')) {
      final id = xmlAttr(a, 'abstractNumId');
      if (id == null) continue;
      abstractFormats[id] = {
        for (final lvl in _kids(a, 'lvl'))
          int.tryParse(xmlAttr(lvl, 'ilvl') ?? '') ?? 0:
              xmlAttr(_kid(lvl, 'numFmt') ?? lvl, 'val') ?? 'bullet',
      };
    }
    for (final n in _kids(doc.rootElement, 'num')) {
      final id = xmlAttr(n, 'numId');
      final absEl = _kid(n, 'abstractNumId');
      final abs = absEl == null ? null : xmlAttr(absEl, 'val');
      if (id != null && abs != null && abstractFormats[abs] != null) {
        _formats[id] = abstractFormats[abs]!;
      }
    }
  }

  final _formats = <String, Map<int, String>>{};
  final _counters = <String, List<int>>{};

  String bullet(String numId, int level) {
    final fmt = _formats[numId]?[level] ?? 'bullet';
    if (fmt == 'bullet' || fmt == 'none') return '•';
    final c = _counters.putIfAbsent(numId, () => List.filled(10, 0));
    c[level]++;
    for (var i = level + 1; i < c.length; i++) {
      c[i] = 0;
    }
    final n = c[level];
    return switch (fmt) {
      'lowerLetter' => '${String.fromCharCode(96 + ((n - 1) % 26) + 1)})',
      'upperLetter' => '${String.fromCharCode(64 + ((n - 1) % 26) + 1)}.',
      'lowerRoman' => '${_roman(n).toLowerCase()}.',
      'upperRoman' => '${_roman(n)}.',
      _ => '$n.',
    };
  }

  static String _roman(int n) {
    const vals = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
    const syms = [
      'M',
      'CM',
      'D',
      'CD',
      'C',
      'XC',
      'L',
      'XL',
      'X',
      'IX',
      'V',
      'IV',
      'I',
    ];
    final b = StringBuffer();
    for (var i = 0; i < vals.length; i++) {
      while (n >= vals[i]) {
        b.write(syms[i]);
        n -= vals[i];
      }
    }
    return b.toString();
  }
}

class _DocxParser {
  _DocxParser({
    required this.headingStyles,
    required this.numbering,
    required this.links,
  });

  final Map<String, int> headingStyles;
  final _DocxNumbering numbering;
  final Map<String, String> links;
  final out = <DocBlock>[];

  void container(XmlElement e) {
    for (final c in e.childElements) {
      switch (c.localName) {
        case 'p':
          paragraph(c);
        case 'tbl':
          table(c);
        case 'sdt':
          final content = _kid(c, 'sdtContent');
          if (content != null) container(content);
      }
    }
  }

  void paragraph(XmlElement para) {
    final pPr = _kid(para, 'pPr');
    final styleEl = pPr == null ? null : _kid(pPr, 'pStyle');
    final style = styleEl == null ? null : xmlAttr(styleEl, 'val');
    final heading = style == null ? 0 : (headingStyles[style] ?? 0);

    String? bullet;
    var indent = 0;
    final numPr = pPr == null ? null : _kid(pPr, 'numPr');
    if (numPr != null) {
      final idEl = _kid(numPr, 'numId');
      final lvlEl = _kid(numPr, 'ilvl');
      final numId = idEl == null ? null : xmlAttr(idEl, 'val');
      final level =
          int.tryParse(lvlEl == null ? '' : xmlAttr(lvlEl, 'val') ?? '') ?? 0;
      if (numId != null && numId != '0') {
        bullet = numbering.bullet(numId, level);
        indent = level + 1;
      }
    }

    final spans = _merge(runs(para));
    if (spans.isEmpty && bullet == null) {
      // Paragraphe vide : conservé comme espacement, sauf en double.
      if (out.isNotEmpty &&
          out.last is TextBlock &&
          (out.last as TextBlock).spans.isEmpty) {
        return;
      }
    }
    out.add(
      TextBlock(spans, headingLevel: heading, bullet: bullet, indent: indent),
    );
  }

  List<DocSpan> runs(XmlElement e, {String? link}) {
    final spans = <DocSpan>[];
    for (final c in e.childElements) {
      switch (c.localName) {
        case 'r':
          final rPr = _kid(c, 'rPr');
          final bold = _onOff(rPr, 'b');
          final italic = _onOff(rPr, 'i');
          final underline = _onOff(rPr, 'u') || link != null;
          final strike = _onOff(rPr, 'strike');
          final text = StringBuffer();
          for (final t in c.childElements) {
            switch (t.localName) {
              case 't':
                text.write(t.innerText);
              case 'tab':
                text.write('\t');
              case 'br' || 'cr':
                text.write('\n');
              case 'noBreakHyphen':
                text.write('-');
            }
          }
          spans.add(
            DocSpan(
              text.toString(),
              bold: bold,
              italic: italic,
              underline: underline,
              strike: strike,
              link: link,
            ),
          );
        case 'hyperlink':
          final id = xmlRelId(c);
          spans.addAll(runs(c, link: (id != null ? links[id] : null) ?? ''));
        case 'ins' || 'smartTag' || 'fldSimple':
          spans.addAll(runs(c, link: link));
        case 'sdt':
          final content = _kid(c, 'sdtContent');
          if (content != null) spans.addAll(runs(content, link: link));
      }
    }
    return spans;
  }

  void table(XmlElement tbl) {
    final rows = <List<String>>[];
    for (final tr in _kids(tbl, 'tr')) {
      rows.add([
        for (final tc in _kids(tr, 'tc'))
          _kids(tc, 'p')
              .map((p) => _merge(runs(p)).map((s) => s.text).join())
              .join('\n')
              .trim(),
      ]);
    }
    if (rows.isEmpty) return;
    final cols = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    out.add(TableBlock(rows, columnCount: cols, firstRowIsHeader: true));
  }
}

// ---------------------------------------------------------------- PowerPoint

ParsedDocument parsePptx(Uint8List bytes) {
  final zip = OoxmlZip(bytes);
  const presPath = 'ppt/presentation.xml';
  final pres = zip.xml(presPath);
  if (pres == null) throw const FormatException('Fichier PowerPoint invalide');
  final rels = zip.rels(presPath);

  final blocks = <DocBlock>[];
  var number = 0;
  for (final sld in _desc(pres.rootElement, 'sldId')) {
    final relId = xmlRelId(sld);
    final path = relId == null ? null : rels[relId];
    final slide = path == null ? null : zip.xml(path);
    if (slide == null) continue;
    number++;
    blocks.add(SectionBlock('Diapositive $number'));
    final before = blocks.length;
    final tree = _desc(slide.rootElement, 'spTree').firstOrNull;
    if (tree != null) _pptxShapes(tree, blocks);
    if (blocks.length == before) {
      blocks.add(
        const TextBlock([DocSpan('(diapositive sans texte)', italic: true)]),
      );
    }
  }
  return ParsedDocument(blocks);
}

void _pptxShapes(XmlElement tree, List<DocBlock> out) {
  for (final shape in tree.childElements) {
    switch (shape.localName) {
      case 'sp':
        final ph = _desc(shape, 'ph').firstOrNull;
        final phType = ph == null ? null : xmlAttr(ph, 'type');
        final isTitle = phType == 'title' || phType == 'ctrTitle';
        final isSubtitle = phType == 'subTitle';
        final body = _kid(shape, 'txBody');
        if (body == null) continue;
        for (final para in _kids(body, 'p')) {
          final spans = _merge([
            for (final r in para.childElements)
              if (r.localName == 'r' || r.localName == 'fld')
                _pptxRun(r)
              else if (r.localName == 'br')
                const DocSpan('\n'),
          ]);
          if (spans.isEmpty) continue;
          final pPr = _kid(para, 'pPr');
          final level =
              int.tryParse(pPr == null ? '' : xmlAttr(pPr, 'lvl') ?? '') ?? 0;
          final noBullet = pPr != null && _kid(pPr, 'buNone') != null;
          final hasBullet =
              pPr != null &&
              (_kid(pPr, 'buChar') != null || _kid(pPr, 'buAutoNum') != null);
          // Les zones de corps (placeholder sans type ou « body ») ont des puces par défaut.
          final bodyPlaceholder =
              ph != null && (phType == null || phType == 'body');
          final bullet =
              !isTitle &&
                  !isSubtitle &&
                  !noBullet &&
                  (hasBullet || bodyPlaceholder)
              ? '•'
              : null;
          out.add(
            TextBlock(
              spans,
              headingLevel: isTitle ? 2 : (isSubtitle ? 4 : 0),
              bullet: bullet,
              indent: bullet != null ? level + 1 : level,
            ),
          );
        }
      case 'graphicFrame':
        final tbl = _desc(shape, 'tbl').firstOrNull;
        if (tbl == null) continue;
        final rows = [
          for (final tr in _kids(tbl, 'tr'))
            [
              for (final tc in _kids(tr, 'tc'))
                _desc(tc, 'p')
                    .map((p) => _desc(p, 't').map((t) => t.innerText).join())
                    .join('\n')
                    .trim(),
            ],
        ];
        if (rows.isEmpty) continue;
        final cols = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
        out.add(TableBlock(rows, columnCount: cols, firstRowIsHeader: true));
      case 'grpSp':
        _pptxShapes(shape, out);
    }
  }
}

DocSpan _pptxRun(XmlElement r) {
  final rPr = _kid(r, 'rPr');
  bool flag(String name) {
    final v = rPr == null ? null : xmlAttr(rPr, name);
    return v == '1' || v == 'true';
  }

  final u = rPr == null ? null : xmlAttr(rPr, 'u');
  return DocSpan(
    _kid(r, 't')?.innerText ?? '',
    bold: flag('b'),
    italic: flag('i'),
    underline: u != null && u != 'none',
    strike: (rPr == null ? null : xmlAttr(rPr, 'strike')) == 'sngStrike',
  );
}
