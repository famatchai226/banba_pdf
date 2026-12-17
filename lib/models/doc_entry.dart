import 'package:path/path.dart' as p;

/// Types de documents pris en charge.
enum DocKind { pdf, text, markdown, word, excel, excelLegacy, csv, powerpoint }

/// Types affichés par la visionneuse de tableaux.
const spreadsheetKinds = {DocKind.excel, DocKind.excelLegacy, DocKind.csv};

const Map<String, DocKind> _extensions = {
  '.pdf': DocKind.pdf,
  '.txt': DocKind.text,
  '.text': DocKind.text,
  '.log': DocKind.text,
  '.md': DocKind.markdown,
  '.markdown': DocKind.markdown,
  '.docx': DocKind.word,
  '.xlsx': DocKind.excel,
  '.xlsm': DocKind.excel,
  '.xls': DocKind.excelLegacy,
  '.csv': DocKind.csv,
  '.pptx': DocKind.powerpoint,
};

/// Extensions acceptées (sans le point).
final List<String> supportedExtensions = _extensions.keys
    .map((e) => e.substring(1))
    .toList();

/// Type d'un fichier d'après son nom, ou null s'il n'est pas pris en charge.
DocKind? docKindOf(String fileName) =>
    _extensions[p.extension(fileName).toLowerCase()];

/// Un document connu de l'application : fichier, position de lecture et marque-pages.
///
/// Pour un PDF, [lastPage] et [pageCount] sont des pages. Pour les autres
/// formats, ce sont des numéros de bloc (paragraphe, ligne de tableau…).
class DocEntry {
  DocEntry({
    required this.path,
    required this.name,
    this.lastPage = 1,
    this.pageCount = 0,
    this.lastSection = 0,
    DateTime? lastOpened,
    List<int>? bookmarks,
  }) : lastOpened = lastOpened ?? DateTime.now(),
       bookmarks = bookmarks ?? [];

  final String path;
  final String name;
  int lastPage;

  /// Nombre de pages, connu après la première ouverture (0 = inconnu).
  int pageCount;

  /// Tableurs : feuille affichée en dernier (0-based). [lastPage] est alors la ligne.
  int lastSection;
  DateTime lastOpened;
  final List<int> bookmarks;

  DocKind? get kind => docKindOf(name);

  factory DocEntry.fromJson(Map<String, dynamic> json) => DocEntry(
    path: json['path'] as String,
    name: json['name'] as String,
    lastPage: json['lastPage'] as int? ?? 1,
    pageCount: json['pageCount'] as int? ?? 0,
    lastSection: json['lastSection'] as int? ?? 0,
    lastOpened: DateTime.tryParse(json['lastOpened'] as String? ?? ''),
    bookmarks: (json['bookmarks'] as List?)?.cast<int>().toList(),
  );

  Map<String, dynamic> toJson() => {
    'path': path,
    'name': name,
    'lastPage': lastPage,
    'pageCount': pageCount,
    'lastSection': lastSection,
    'lastOpened': lastOpened.toIso8601String(),
    'bookmarks': bookmarks,
  };

  /// Avancement de la lecture entre 0 et 1, ou null si le nombre de pages est inconnu.
  double? get progress =>
      pageCount > 0 ? (lastPage / pageCount).clamp(0.0, 1.0) : null;
}
