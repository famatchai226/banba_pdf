import 'package:material_ui/material_ui.dart';

import '../documents/doc_model.dart';

/// Recherche en cours : motif et occurrence active (bloc + rang dans le bloc).
class SearchHighlight {
  const SearchHighlight(this.query, {this.activeBlock, this.activeOccurrence});

  final String query;
  final int? activeBlock;
  final int? activeOccurrence;
}

/// Positions (début) des occurrences de [query] dans [text], sans casse.
List<int> findOccurrences(String text, String query) {
  final q = query.toLowerCase();
  if (q.isEmpty) return const [];
  final t = text.toLowerCase();
  if (t.length != text.length) return const [];
  final out = <int>[];
  var i = t.indexOf(q);
  while (i >= 0) {
    out.add(i);
    i = t.indexOf(q, i + q.length);
  }
  return out;
}

/// Affiche un bloc de document.
class DocBlockView extends StatelessWidget {
  const DocBlockView({
    super.key,
    required this.block,
    required this.index,
    this.highlight,
  });

  final DocBlock block;
  final int index;
  final SearchHighlight? highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return switch (block) {
      final TextBlock b => _text(context, theme, b),
      final TableBlock b => _table(context, theme, b),
      final SectionBlock b => Padding(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
        child: Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: _highlighted(context, [
                    DocSpan(b.title, bold: true),
                  ], b.title),
                ),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ],
        ),
      ),
      RuleBlock() => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Divider(),
      ),
    };
  }

  Widget _text(BuildContext context, ThemeData theme, TextBlock b) {
    final base =
        switch (b.headingLevel) {
          1 => theme.textTheme.headlineMedium,
          2 => theme.textTheme.headlineSmall,
          3 => theme.textTheme.titleLarge,
          4 => theme.textTheme.titleMedium,
          5 || 6 => theme.textTheme.titleSmall,
          _ => theme.textTheme.bodyLarge,
        }?.copyWith(
          fontFamily: b.monospace ? 'monospace' : null,
          fontWeight: b.headingLevel > 0 ? FontWeight.w600 : null,
          height: b.monospace ? 1.3 : 1.45,
        );
    final text = b.plainText;
    Widget child = Text.rich(
      TextSpan(children: _highlighted(context, b.spans, text)),
      style: base,
    );
    if (b.bullet != null) {
      child = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 28,
            child: Text(b.bullet!, style: base, textAlign: TextAlign.center),
          ),
          Expanded(child: child),
        ],
      );
    }
    final scheme = theme.colorScheme;
    return Container(
      margin: EdgeInsets.only(
        left: 16.0 + b.indent * 16.0,
        right: 16,
        top: b.headingLevel > 0 ? 14 : 0,
        bottom: b.monospace ? 0 : (b.headingLevel > 0 ? 6 : 4),
      ),
      padding: b.quote || b.monospace
          ? const EdgeInsets.symmetric(horizontal: 10, vertical: 1)
          : null,
      decoration: b.quote
          ? BoxDecoration(
              border: Border(
                left: BorderSide(color: scheme.outlineVariant, width: 3),
              ),
            )
          : b.monospace
          ? BoxDecoration(color: scheme.surfaceContainerHighest)
          : null,
      child: child,
    );
  }

  List<InlineSpan> _highlighted(
    BuildContext context,
    List<DocSpan> spans,
    String fullText,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final h = highlight;
    final ranges = <(int, int, bool)>[];
    if (h != null && h.query.isNotEmpty) {
      final occ = findOccurrences(fullText, h.query);
      for (var i = 0; i < occ.length; i++) {
        final active = h.activeBlock == index && h.activeOccurrence == i;
        ranges.add((occ[i], occ[i] + h.query.length, active));
      }
    }

    final out = <InlineSpan>[];
    var pos = 0;
    for (final s in spans) {
      final style = TextStyle(
        fontWeight: s.bold ? FontWeight.bold : null,
        fontStyle: s.italic ? FontStyle.italic : null,
        fontFamily: s.code ? 'monospace' : null,
        backgroundColor: s.code ? scheme.surfaceContainerHighest : null,
        color: s.link != null ? scheme.primary : null,
        decoration: TextDecoration.combine([
          if (s.underline) TextDecoration.underline,
          if (s.strike) TextDecoration.lineThrough,
        ]),
      );
      final start = pos;
      final end = pos + s.text.length;
      pos = end;
      var cursor = start;
      for (final (rs, re, active) in ranges) {
        if (re <= cursor || rs >= end) continue;
        final a = rs.clamp(cursor, end);
        final b = re.clamp(cursor, end);
        if (a > cursor) {
          out.add(
            TextSpan(
              text: s.text.substring(cursor - start, a - start),
              style: style,
            ),
          );
        }
        out.add(
          TextSpan(
            text: s.text.substring(a - start, b - start),
            style: style.copyWith(
              backgroundColor: active
                  ? Colors.orange
                  : Colors.yellow.withValues(alpha: 0.6),
              color: Colors.black,
            ),
          ),
        );
        cursor = b;
      }
      if (cursor < end) {
        out.add(TextSpan(text: s.text.substring(cursor - start), style: style));
      }
    }
    return out;
  }

  Widget _table(BuildContext context, ThemeData theme, TableBlock b) {
    final scheme = theme.colorScheme;
    final labels = b.rowLabels;
    final hasLabels = labels != null;
    final style = theme.textTheme.bodyMedium;
    final q = highlight?.query ?? '';

    Widget cell(String text, {bool header = false, bool label = false}) {
      final match = q.isNotEmpty && findOccurrences(text, q).isNotEmpty;
      return Container(
        color: match
            ? Colors.yellow.withValues(alpha: 0.5)
            : header || label
            ? scheme.surfaceContainerHighest
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        alignment: label ? Alignment.center : Alignment.centerLeft,
        child: Text(
          text,
          style: style?.copyWith(
            fontWeight: header ? FontWeight.bold : null,
            color: label ? scheme.onSurfaceVariant : null,
          ),
        ),
      );
    }

    // Petites tables : largeur de l'écran. Sinon colonnes fixes + défilement.
    final fit = b.columnCount <= 3 && !hasLabels;
    final widths = <int, TableColumnWidth>{
      if (hasLabels) 0: const FixedColumnWidth(48),
      for (var c = 0; c < b.columnCount; c++)
        c + (hasLabels ? 1 : 0): fit
            ? const FlexColumnWidth()
            : const FixedColumnWidth(140),
    };
    final table = Table(
      columnWidths: widths,
      defaultVerticalAlignment: TableCellVerticalAlignment.top,
      border: TableBorder.all(color: scheme.outlineVariant, width: 0.5),
      children: [
        for (var r = 0; r < b.rows.length; r++)
          TableRow(
            children: [
              if (hasLabels) cell(labels[r], label: true),
              for (var c = 0; c < b.columnCount; c++)
                cell(
                  c < b.rows[r].length ? b.rows[r][c] : '',
                  header: r == 0 && b.firstRowIsHeader,
                ),
            ],
          ),
      ],
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: hasLabels ? 0 : 16,
        vertical: hasLabels ? 0 : 8,
      ),
      // Excel (avec numéros de ligne) : le défilement horizontal est géré par
      // l'écran entier, pour que tous les morceaux du tableau restent alignés.
      child: fit || hasLabels
          ? table
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: hasLabels ? 8 : 0),
              child: table,
            ),
    );
  }
}
