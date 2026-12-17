/// Modèle commun aux documents non-PDF (txt, md, docx, xlsx, pptx).
/// Un document est une liste de blocs affichés dans une liste paresseuse.
library;

class DocSpan {
  const DocSpan(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.code = false,
    this.link,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;
  final bool code;
  final String? link;
}

sealed class DocBlock {
  const DocBlock();

  /// Texte brut du bloc, utilisé pour la recherche.
  String get plainText;
}

/// Paragraphe, titre ou élément de liste.
class TextBlock extends DocBlock {
  const TextBlock(
    this.spans, {
    this.headingLevel = 0,
    this.bullet,
    this.indent = 0,
    this.monospace = false,
    this.quote = false,
  });

  final List<DocSpan> spans;

  /// 0 = paragraphe, 1 à 6 = titre.
  final int headingLevel;

  /// Puce ou numéro affiché avant le texte (« • », « 3. »).
  final String? bullet;
  final int indent;
  final bool monospace;
  final bool quote;

  @override
  String get plainText => spans.map((s) => s.text).join();
}

/// Morceau de tableau. Les grands tableaux (Excel) sont découpés en
/// plusieurs blocs pour rester fluides ; [columnCount] reste commun.
class TableBlock extends DocBlock {
  const TableBlock(
    this.rows, {
    required this.columnCount,
    this.firstRowIsHeader = false,
    this.rowLabels,
  });

  final List<List<String>> rows;
  final int columnCount;
  final bool firstRowIsHeader;

  /// Numéros de lignes affichés à gauche (Excel), ou null.
  final List<String>? rowLabels;

  @override
  String get plainText => rows.map((r) => r.join('\t')).join('\n');
}

/// En-tête de section : feuille Excel, diapositive PowerPoint.
class SectionBlock extends DocBlock {
  const SectionBlock(this.title);

  final String title;

  @override
  String get plainText => title;
}

class RuleBlock extends DocBlock {
  const RuleBlock();

  @override
  String get plainText => '';
}

class ParsedDocument {
  ParsedDocument(this.blocks)
    : sections = [
        for (var i = 0; i < blocks.length; i++)
          if (blocks[i] is SectionBlock) i,
      ];

  final List<DocBlock> blocks;

  /// Index des [SectionBlock] (navigation entre feuilles ou diapositives).
  final List<int> sections;
}
