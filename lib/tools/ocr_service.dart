import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_tesseract_ocr/flutter_tesseract_ocr.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

/// Langues Tesseract embarquées (assets/tessdata).
const ocrLanguages = 'fra+eng';

/// Résolution de rendu des pages PDF pour l'OCR.
const ocrDpi = 250;

/// Plus grand côté maximal d'une page rendue pour l'OCR.
const ocrMaxSide = 3200;

/// Texte reconnu, page par page.
class OcrResult {
  const OcrResult(this.pages);

  /// Une entrée par page : (numéro de page 1…, texte).
  final List<(int, String)> pages;

  String get fullText => [
    for (final (n, text) in pages) '— Page $n —\n${text.trim()}',
  ].join('\n\n');
}

/// Vrai si le texte natif d'une page PDF suffit (pas besoin d'OCR).
bool hasUsableText(String? text) =>
    text != null && text.replaceAll(RegExp(r'\s'), '').length >= 20;

/// Reconnaît le texte d'une image (JPEG, PNG) avec Tesseract, hors ligne.
Future<String> ocrImageFile(String path) =>
    FlutterTesseractOcr.extractText(
      path,
      language: ocrLanguages,
      args: {'psm': '3', 'preserve_interword_spaces': '1'},
    );

/// Reconnaît le texte des pages [pageNumbers] (1…) du PDF [path].
/// Une page qui contient déjà du texte est lue directement, sans OCR.
/// [onProgress] reçoit (pages faites, total) ; [isCancelled] permet d'arrêter.
Future<OcrResult> ocrPdf(
  String path,
  List<int> pageNumbers, {
  void Function(int done, int total)? onProgress,
  bool Function()? isCancelled,
}) async {
  final results = <(int, String)>[];
  final tmpDir = Directory(
    p.join((await getTemporaryDirectory()).path, 'ocr'),
  );
  await tmpDir.create(recursive: true);
  final doc = await PdfDocument.openFile(path);
  try {
    for (final n in pageNumbers) {
      if (isCancelled?.call() ?? false) break;
      final page = doc.pages[n - 1];
      final native = (await page.loadText())?.fullText;
      if (hasUsableText(native)) {
        results.add((n, native!));
      } else {
        results.add((n, await _ocrPage(page, tmpDir)));
      }
      onProgress?.call(results.length, pageNumbers.length);
    }
  } finally {
    await doc.dispose();
  }
  return OcrResult(results);
}

Future<String> _ocrPage(PdfPage page, Directory tmpDir) async {
  var scale = ocrDpi / 72;
  final longest = math.max(page.width, page.height) * scale;
  if (longest > ocrMaxSide) scale *= ocrMaxSide / longest;
  final w = (page.width * scale).round(), h = (page.height * scale).round();
  final image = await page.render(
    fullWidth: w.toDouble(),
    fullHeight: h.toDouble(),
    width: w,
    height: h,
    backgroundColor: 0xFFFFFFFF,
  );
  if (image == null) return '';
  final Uint8List jpeg;
  try {
    jpeg = await compute(_bgraToJpeg, (image.pixels, image.width, image.height));
  } finally {
    image.dispose();
  }
  final file = File(p.join(tmpDir.path, 'page_${page.pageNumber}.jpg'));
  await file.writeAsBytes(jpeg);
  try {
    return await ocrImageFile(file.path);
  } finally {
    file.delete().ignore();
  }
}

Uint8List _bgraToJpeg((Uint8List, int, int) args) {
  final (pixels, w, h) = args;
  final image = img.Image.fromBytes(
    width: w,
    height: h,
    bytes: pixels.buffer,
    bytesOffset: pixels.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.bgra,
  );
  return img.encodeJpg(image, quality: 92);
}
