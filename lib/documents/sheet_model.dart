/// Modèle des tableurs (.xlsx, .xls, .csv).
library;

class Sheet {
  Sheet(this.name, this.rows, {this.truncated = false})
    : columnCount = rows.fold(0, (m, r) => r.length > m ? r.length : m);

  final String name;

  /// Lignes, chacune coupée après sa dernière cellule non vide (stockage creux).
  final List<List<String>> rows;
  final int columnCount;

  /// La feuille dépassait les limites et a été coupée.
  final bool truncated;

  int get rowCount => rows.length;

  String cell(int row, int column) {
    if (row >= rows.length) return '';
    final r = rows[row];
    return column < r.length ? r[column] : '';
  }
}

class Workbook {
  const Workbook(this.sheets);

  final List<Sheet> sheets;
}

/// Une cellule trouvée par la recherche.
typedef CellRef = ({int sheet, int row, int column});

/// Cellules contenant [query] (sans casse), dans l'ordre de lecture.
List<CellRef> searchWorkbook(Workbook wb, String query) {
  final q = query.trim().toLowerCase();
  final out = <CellRef>[];
  if (q.isEmpty) return out;
  for (var s = 0; s < wb.sheets.length; s++) {
    final rows = wb.sheets[s].rows;
    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      for (var c = 0; c < row.length; c++) {
        if (row[c].isNotEmpty && row[c].toLowerCase().contains(q)) {
          out.add((sheet: s, row: r, column: c));
        }
      }
    }
  }
  return out;
}

/// Nom de colonne Excel : 0 → A, 25 → Z, 26 → AA.
String columnName(int index) {
  var n = index + 1;
  final chars = <int>[];
  while (n > 0) {
    final r = (n - 1) % 26;
    chars.add(65 + r);
    n = (n - 1) ~/ 26;
  }
  return String.fromCharCodes(chars.reversed);
}

/// Index de colonne depuis une référence « B12 » (0-based).
int columnIndexOf(String ref) {
  var n = 0;
  for (final ch in ref.codeUnits) {
    final u = ch & ~0x20; // majuscule
    if (u < 65 || u > 90) break;
    n = n * 26 + (u - 64);
  }
  return n - 1;
}

/// Constructeur de feuille creuse, avec limites de taille.
class SheetBuilder {
  SheetBuilder(this.name, {this.maxRows = 50000, this.maxColumns = 200});

  final String name;
  final int maxRows;
  final int maxColumns;
  final _rows = <int, List<String>>{};
  var _lastRow = -1;
  var truncated = false;

  void set(int row, int column, String value) {
    if (value.isEmpty || row < 0 || column < 0) return;
    if (row >= maxRows || column >= maxColumns) {
      truncated = true;
      return;
    }
    final r = _rows[row] ??= <String>[];
    while (r.length <= column) {
      r.add('');
    }
    r[column] = value;
    if (row > _lastRow) _lastRow = row;
  }

  Sheet build() {
    const empty = <String>[];
    return Sheet(name, [
      for (var r = 0; r <= _lastRow; r++) _rows[r] ?? empty,
    ], truncated: truncated);
  }
}

// --------------------------------------------------------------- formats

/// Format d'affichage d'une cellule numérique, déduit du code de format Excel.
enum NumberStyle { general, date, time, dateTime, percent }

NumberStyle numberStyleFor(int formatId, String? formatCode) {
  if (formatId >= 14 && formatId <= 17) return NumberStyle.date;
  if ((formatId >= 18 && formatId <= 21) ||
      (formatId >= 45 && formatId <= 47)) {
    return NumberStyle.time;
  }
  if (formatId == 22) return NumberStyle.dateTime;
  if (formatId == 9 || formatId == 10) return NumberStyle.percent;
  if (formatCode == null) return NumberStyle.general;
  // Retire les textes entre guillemets, les [couleurs], et les caractères échappés.
  final code = formatCode
      .replaceAll(RegExp(r'"[^"]*"'), '')
      .replaceAll(RegExp(r'\[[^\]]*\]'), '')
      .replaceAll(RegExp(r'\\.'), '')
      .toLowerCase();
  final hasDate = code.contains('y') || code.contains('d');
  final hasTime = code.contains('h') || code.contains('s');
  if (hasDate && hasTime) return NumberStyle.dateTime;
  if (hasDate) return NumberStyle.date;
  if (hasTime) return NumberStyle.time;
  // « m » seul (mois) avec séparateurs de date.
  if (RegExp(r'm+[/\-.]').hasMatch(code) ||
      RegExp(r'[/\-.]m+').hasMatch(code)) {
    return NumberStyle.date;
  }
  if (code.contains('%')) return NumberStyle.percent;
  return NumberStyle.general;
}

String formatNumber(double n, NumberStyle style, {bool date1904 = false}) {
  switch (style) {
    case NumberStyle.general:
      return formatGeneral(n);
    case NumberStyle.percent:
      return '${formatGeneral(double.parse((n * 100).toStringAsFixed(10)))} %';
    case NumberStyle.date || NumberStyle.time || NumberStyle.dateTime:
      if (n < 0 || n > 2958465) return formatGeneral(n);
      final base = date1904
          ? DateTime.utc(1904, 1, 1)
          : DateTime.utc(1899, 12, 30);
      final ms = (n * 86400000).round();
      final d = base.add(Duration(milliseconds: ms));
      String two(int v) => v.toString().padLeft(2, '0');
      final date = '${two(d.day)}/${two(d.month)}/${d.year}';
      final time = d.second == 0
          ? '${two(d.hour)}:${two(d.minute)}'
          : '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
      return switch (style) {
        NumberStyle.date => date,
        NumberStyle.time => time,
        _ => '$date $time',
      };
  }
}

/// Affichage « général » : entiers sans décimales, flottants arrondis
/// (0.30000000000000004 → 0.3).
String formatGeneral(double n) {
  if (n.isNaN || n.isInfinite) return n.toString();
  if (n == n.roundToDouble() && n.abs() < 1e15) return n.toInt().toString();
  final s = n.toStringAsPrecision(12);
  if (s.contains('e')) return s;
  return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}
