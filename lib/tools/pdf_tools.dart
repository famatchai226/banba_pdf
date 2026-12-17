import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

/// Largeur d'une page A4 en points (1/72 de pouce).
const a4Width = 595.0;

/// Une page du PDF à produire : son index dans le document d'origine (0…)
/// et le nombre de quarts de tour à ajouter.
class PageEdit {
  const PageEdit(this.source, [this.quarterTurns = 0]);

  final int source;
  final int quarterTurns;

  PageEdit rotated() => PageEdit(source, (quarterTurns + 1) % 4);

  @override
  bool operator ==(Object other) =>
      other is PageEdit &&
      other.source == source &&
      other.quarterTurns == quarterTurns;

  @override
  int get hashCode => Object.hash(source, quarterTurns);

  @override
  String toString() => 'PageEdit($source, $quarterTurns)';
}

/// Liste des pages d'un document de [count] pages, sans modification.
List<PageEdit> identityEdits(int count) => [
  for (var i = 0; i < count; i++) PageEdit(i),
];

/// Déplace l'élément [from] à la position finale [to]
/// (sémantique de `onReorderItem`).
List<T> moveItem<T>(List<T> items, int from, int to) {
  final list = [...items];
  list.insert(to, list.removeAt(from));
  return list;
}

/// Vrai si [edits] ne change rien au document de [count] pages.
bool isIdentity(List<PageEdit> edits, int count) =>
    edits.length == count &&
    [for (var i = 0; i < count; i++) edits[i] == PageEdit(i)].every((e) => e);

/// Taille (largeur, hauteur) en pixels lue dans l'en-tête d'un JPEG,
/// sans le décoder. `null` si l'en-tête est illisible.
(int, int)? jpegSize(Uint8List b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  var i = 2;
  while (i + 9 < b.length) {
    if (b[i] != 0xFF) return null;
    final marker = b[i + 1];
    if (marker == 0xFF) {
      i++;
      continue;
    }
    final len = (b[i + 2] << 8) | b[i + 3];
    // SOF0…SOF15 sauf DHT (C4), JPG (C8) et DAC (CC).
    if (marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC) {
      final h = (b[i + 5] << 8) | b[i + 6];
      final w = (b[i + 7] << 8) | b[i + 8];
      return (w, h);
    }
    i += 2 + len;
  }
  return null;
}

/// Chemin libre `<dir>/<base>.<ext>`, ou `<base> (2).<ext>`, `(3)`…
String uniquePath(
  String dir,
  String base,
  bool Function(String) exists, {
  String ext = 'pdf',
}) {
  var candidate = p.join(dir, '$base.$ext');
  for (var n = 2; exists(candidate); n++) {
    candidate = p.join(dir, '$base ($n).$ext');
  }
  return candidate;
}

/// Nom de fichier sans caractères interdits par Android.
String sanitizeFileName(String name) {
  final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), ' ').trim();
  return cleaned.isEmpty ? 'Document' : cleaned;
}

/// Dossier des documents de la bibliothèque (le même que l'import).
Future<String> libraryDir() async {
  final dir = Directory(
    p.join((await getApplicationDocumentsDirectory()).path, 'pdfs'),
  );
  await dir.create(recursive: true);
  return dir.path;
}

/// Chemin libre dans la bibliothèque pour un nouveau fichier nommé [base].
Future<String> newLibraryPath(String base, {String ext = 'pdf'}) async =>
    uniquePath(
      await libraryDir(),
      sanitizeFileName(base),
      (path) => File(path).existsSync(),
      ext: ext,
    );

/// Construit un PDF d'une page par JPEG ([jpegPaths]), chaque page à la
/// largeur A4 et aux proportions de l'image. Écrit le fichier [outPath].
Future<void> buildPdfFromJpegs(List<String> jpegPaths, String outPath) async {
  if (jpegPaths.isEmpty) throw ArgumentError('Aucune page');
  final stamp = DateTime.now().microsecondsSinceEpoch;
  final sources = <PdfDocument>[];
  PdfDocument? out;
  try {
    for (var i = 0; i < jpegPaths.length; i++) {
      final bytes = await File(jpegPaths[i]).readAsBytes();
      final (w, h) = jpegSize(bytes) ?? (1, 1);
      sources.add(
        await PdfDocument.createFromJpegData(
          bytes,
          width: a4Width,
          height: a4Width * h / w,
          sourceName: 'jpeg-$stamp-$i',
        ),
      );
    }
    out = await PdfDocument.createNew(sourceName: 'new-$stamp');
    out.pages = [for (final d in sources) d.pages.first];
    await _writeAtomically(outPath, await out.encodePdf());
  } finally {
    await out?.dispose();
    for (final d in sources) {
      await d.dispose();
    }
  }
}

/// Fusionne [paths] (dans cet ordre) en un seul PDF écrit dans [outPath].
Future<void> mergePdfs(List<String> paths, String outPath) async {
  final stamp = DateTime.now().microsecondsSinceEpoch;
  final sources = <PdfDocument>[];
  PdfDocument? out;
  try {
    for (final path in paths) {
      sources.add(await PdfDocument.openFile(path));
    }
    out = await PdfDocument.createNew(sourceName: 'merge-$stamp');
    out.pages = [
      for (final d in sources) ...d.pages,
    ];
    await _writeAtomically(outPath, await out.encodePdf());
  } finally {
    await out?.dispose();
    for (final d in sources) {
      await d.dispose();
    }
  }
}

/// Réécrit le PDF [path] avec les pages [edits] (ordre, suppressions,
/// rotations) dans [outPath], qui peut être [path] lui-même.
Future<void> rebuildPdf(
  String path,
  List<PageEdit> edits,
  String outPath,
) async {
  if (edits.isEmpty) throw ArgumentError('Aucune page');
  final stamp = DateTime.now().microsecondsSinceEpoch;
  PdfDocument? source;
  PdfDocument? out;
  try {
    source = await PdfDocument.openFile(path);
    final pages = source.pages;
    out = await PdfDocument.createNew(sourceName: 'edit-$stamp');
    out.pages = [
      for (final e in edits)
        e.quarterTurns == 0
            ? pages[e.source]
            : pages[e.source].rotatedBy(PdfPageRotation.values[e.quarterTurns]),
    ];
    final data = await out.encodePdf();
    await _writeAtomically(outPath, data);
  } finally {
    await out?.dispose();
    await source?.dispose();
  }
}

/// Écrit dans un fichier temporaire puis le renomme : le fichier [path]
/// n'est jamais à moitié écrit, même s'il était ouvert ailleurs.
Future<void> _writeAtomically(String path, Uint8List data) async {
  final tmp = File('$path.tmp');
  await tmp.writeAsBytes(data, flush: true);
  await tmp.rename(path);
}
