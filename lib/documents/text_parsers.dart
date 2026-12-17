import 'package:markdown/markdown.dart' as md;

import 'doc_model.dart';

/// Texte brut : un bloc par ligne (les lignes vides sont conservées).
ParsedDocument parsePlainText(String text) {
  final lines = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');
  if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
  return ParsedDocument([
    for (final line in lines) TextBlock([DocSpan(line)]),
  ]);
}

/// Markdown (GitHub Flavored) converti en blocs.
ParsedDocument parseMarkdown(String text) {
  final doc = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  );
  final nodes = doc.parse(text.replaceAll('\r\n', '\n'));
  final out = <DocBlock>[];
  _MarkdownWalker(out).blocks(nodes, indent: 0, quote: false);
  return ParsedDocument(out);
}

class _Style {
  const _Style({
    this.bold = false,
    this.italic = false,
    this.strike = false,
    this.code = false,
    this.link,
  });

  final bool bold, italic, strike, code;
  final String? link;

  _Style copyWith({
    bool? bold,
    bool? italic,
    bool? strike,
    bool? code,
    String? link,
  }) => _Style(
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    strike: strike ?? this.strike,
    code: code ?? this.code,
    link: link ?? this.link,
  );
}

class _MarkdownWalker {
  _MarkdownWalker(this.out);

  final List<DocBlock> out;

  void blocks(List<md.Node> nodes, {required int indent, required bool quote}) {
    for (final node in nodes) {
      if (node is md.Text) {
        if (node.text.trim().isNotEmpty) {
          out.add(
            TextBlock([DocSpan(node.text)], indent: indent, quote: quote),
          );
        }
        continue;
      }
      if (node is! md.Element) continue;
      final tag = node.tag;
      final children = node.children ?? const <md.Node>[];
      switch (tag) {
        case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
          out.add(
            TextBlock(
              inline(children),
              headingLevel: int.parse(tag.substring(1)),
              indent: indent,
              quote: quote,
            ),
          );
        case 'p':
          out.add(TextBlock(inline(children), indent: indent, quote: quote));
        case 'blockquote':
          blocks(children, indent: indent, quote: true);
        case 'pre':
          final code = node.textContent.replaceAll(RegExp(r'\n$'), '');
          for (final line in code.split('\n')) {
            out.add(
              TextBlock(
                [DocSpan(line)],
                monospace: true,
                indent: indent,
                quote: quote,
              ),
            );
          }
        case 'hr':
          out.add(const RuleBlock());
        case 'ul' || 'ol':
          var n = int.tryParse(node.attributes['start'] ?? '') ?? 1;
          for (final li in children.whereType<md.Element>()) {
            final bullet = tag == 'ol' ? '${n++}.' : '•';
            listItem(li, bullet, indent: indent, quote: quote);
          }
        case 'table':
          table(node);
        default:
          // Éléments inconnus : on affiche leur contenu.
          final spans = inline(children);
          if (spans.isNotEmpty) {
            out.add(TextBlock(spans, indent: indent, quote: quote));
          }
      }
    }
  }

  void listItem(
    md.Element li,
    String bullet, {
    required int indent,
    required bool quote,
  }) {
    final children = li.children ?? const <md.Node>[];
    final inlineNodes = <md.Node>[];
    final nested = <md.Node>[];
    for (final c in children) {
      final isBlock =
          c is md.Element &&
          const {'ul', 'ol', 'pre', 'blockquote', 'table', 'p'}.contains(c.tag);
      if (isBlock && (c.tag != 'p' || inlineNodes.isNotEmpty)) {
        nested.add(c);
      } else if (c is md.Element && c.tag == 'p') {
        inlineNodes.addAll(c.children ?? const []);
      } else {
        inlineNodes.add(c);
      }
    }
    // Case à cocher GFM.
    var mark = bullet;
    final first = inlineNodes.isNotEmpty ? inlineNodes.first : null;
    if (first is md.Element && first.tag == 'input') {
      mark = first.attributes['checked'] != null ? '☑' : '☐';
      inlineNodes.removeAt(0);
    }
    out.add(
      TextBlock(
        inline(inlineNodes),
        bullet: mark,
        indent: indent + 1,
        quote: quote,
      ),
    );
    blocks(nested, indent: indent + 1, quote: quote);
  }

  void table(md.Element node) {
    final rows = <List<String>>[];
    var hasHeader = false;
    for (final section in (node.children ?? const []).whereType<md.Element>()) {
      if (section.tag == 'thead') hasHeader = true;
      for (final tr in (section.children ?? const []).whereType<md.Element>()) {
        rows.add([
          for (final cell in (tr.children ?? const []).whereType<md.Element>())
            cell.textContent.trim(),
        ]);
      }
    }
    if (rows.isEmpty) return;
    final cols = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    out.add(TableBlock(rows, columnCount: cols, firstRowIsHeader: hasHeader));
  }

  List<DocSpan> inline(List<md.Node> nodes, [_Style style = const _Style()]) {
    final spans = <DocSpan>[];
    for (final node in nodes) {
      if (node is md.Text) {
        spans.add(_span(node.text, style));
      } else if (node is md.Element) {
        final c = node.children ?? const <md.Node>[];
        switch (node.tag) {
          case 'strong':
            spans.addAll(inline(c, style.copyWith(bold: true)));
          case 'em':
            spans.addAll(inline(c, style.copyWith(italic: true)));
          case 'del':
            spans.addAll(inline(c, style.copyWith(strike: true)));
          case 'code':
            spans.add(_span(node.textContent, style.copyWith(code: true)));
          case 'a':
            spans.addAll(
              inline(c, style.copyWith(link: node.attributes['href'] ?? '')),
            );
          case 'br':
            spans.add(_span('\n', style));
          case 'img':
            spans.add(
              _span(
                '[image : ${node.attributes['alt'] ?? ''}]',
                style.copyWith(italic: true),
              ),
            );
          default:
            spans.addAll(inline(c, style));
        }
      }
    }
    return spans;
  }

  DocSpan _span(String text, _Style s) => DocSpan(
    text,
    bold: s.bold,
    italic: s.italic,
    strike: s.strike,
    code: s.code,
    link: s.link,
    underline: s.link != null,
  );
}
