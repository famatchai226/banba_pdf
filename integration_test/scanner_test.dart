import 'dart:io';
import 'dart:typed_data';

import 'package:banba_pdf/scanner/image_processing.dart';
import 'package:banba_pdf/scanner/scan_session.dart';
import 'package:banba_pdf/services/export_service.dart';
import 'package:banba_pdf/tools/ocr_service.dart';
import 'package:banba_pdf/tools/pdf_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

/// Tests sur appareil du scanner et des outils PDF. Ne touche ni aux
/// récents ni aux réglages : tout est écrit dans un dossier temporaire.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// « Photo » : fond sombre, feuille blanche inclinée avec du texte.
  List<int> fakePhoto(String text) {
    final page = img.Image(width: 1000, height: 1300);
    img.fill(page, color: img.ColorRgb8(250, 250, 245));
    for (var line = 0; line < 4; line++) {
      img.drawString(
        page,
        text,
        font: img.arial48,
        x: 60,
        y: 150 + line * 120,
        color: img.ColorRgb8(20, 20, 20),
      );
    }
    final photo = img.Image(width: 1400, height: 1800);
    img.fill(photo, color: img.ColorRgb8(60, 55, 50));
    img.compositeImage(photo, page, dstX: 200, dstY: 250);
    return img.encodeJpg(photo, quality: 92);
  }

  Future<int> pageCount(String path) async {
    final doc = await PdfDocument.openFile(path);
    try {
      return doc.pages.length;
    } finally {
      await doc.dispose();
    }
  }

  testWidgets('scan → PDF, fusion, organisation et OCR', (tester) async {
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      final dir = Directory(
        p.join((await getTemporaryDirectory()).path, 'scanner_test'),
      );
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);

      // 1. Scan de 3 photos : coins détectés, pages traitées.
      final session = await ScanSession.create();
      final sw = Stopwatch()..start();
      for (var i = 0; i < 3; i++) {
        await session.addPhoto(
          Uint8List.fromList(fakePhoto('BONJOUR BANBA $i')),
        );
      }
      // ignore: avoid_print
      print('3 photos préparées en ${sw.elapsedMilliseconds} ms');
      expect(session.pages, hasLength(3));
      expect(session.isBusy, isFalse);
      final corners = session.pages.first.corners;
      expect(corners, isNot(defaultCorners), reason: 'feuille non détectée');
      // La feuille occupe x 200→1200 / 1400 et y 250→1550 / 1800.
      expect(corners[0].$1, closeTo(200 / 1400, 0.03));
      expect(corners[2].$2, closeTo(1550 / 1800, 0.03));

      // Rotation + filtre N&B sur la 2e page.
      final second = session.pages[1];
      second.quarterTurns = 1;
      second.filter = ScanFilter.blackWhite;
      await session.process(second);
      final rotated = img.decodeJpg(
        await File(second.processedPath!).readAsBytes(),
      )!;
      expect(rotated.width, greaterThan(rotated.height));

      final scanPdf = p.join(dir.path, 'scan.pdf');
      sw.reset();
      await buildPdfFromJpegs(session.processedPaths, scanPdf);
      // ignore: avoid_print
      print('PDF de 3 pages créé en ${sw.elapsedMilliseconds} ms');
      expect(await pageCount(scanPdf), 3);
      session.dispose();

      // Copie publique dans Téléchargements/Banba.
      final exported = await exportToDownloads(scanPdf);
      // ignore: avoid_print
      print('Exporté : $exported');
      expect(exported, isNotNull);
      expect(exported, contains('Download/Banba/scan'));
      final publicFile = File(exported!);
      expect(await publicFile.length(), await File(scanPdf).length());
      await publicFile.delete();

      // 2. Fusion : 3 + 3 pages.
      final merged = p.join(dir.path, 'fusion.pdf');
      await mergePdfs([scanPdf, scanPdf], merged);
      expect(await pageCount(merged), 6);

      // 3. Organisation : garde les pages 3 et 1, tourne la 1.
      final edited = p.join(dir.path, 'edit.pdf');
      await rebuildPdf(merged, const [PageEdit(2), PageEdit(0, 1)], edited);
      final doc = await PdfDocument.openFile(edited);
      try {
        expect(doc.pages, hasLength(2));
        expect(doc.pages[1].rotation, PdfPageRotation.clockwise90);
        expect(doc.pages[1].width, greaterThan(doc.pages[1].height));
      } finally {
        await doc.dispose();
      }

      // Réécriture du fichier sur lui-même.
      await rebuildPdf(edited, const [PageEdit(0)], edited);
      expect(await pageCount(edited), 1);

      // 4. OCR d'une page scannée (pas de texte natif).
      sw.reset();
      final ocr = await ocrPdf(scanPdf, [1]);
      // ignore: avoid_print
      print('OCR 1 page en ${sw.elapsedMilliseconds} ms : '
          '${ocr.fullText.replaceAll('\n', ' | ')}');
      expect(ocr.fullText.toUpperCase(), contains('BONJOUR'));
      expect(ocr.fullText.toUpperCase(), contains('BANBA'));

      await dir.delete(recursive: true);
    });
  });
}
