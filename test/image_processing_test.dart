import 'dart:typed_data';

import 'package:banba_pdf/scanner/image_processing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// Fond sombre avec une « feuille » blanche inclinée aux coins donnés (px).
img.Image _photoWithPage(int w, int h, List<(int, int)> quad) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(40, 50, 60));
  img.fillPolygon(
    image,
    vertices: [for (final (x, y) in quad) img.Point(x, y)],
    color: img.ColorRgb8(245, 245, 240),
  );
  return image;
}

void main() {
  test('détecte les coins d\'une feuille claire sur fond sombre', () {
    const w = 800, h = 1000;
    const quad = [(150, 120), (680, 180), (640, 900), (110, 850)];
    final corners = detectCornersInImage(_photoWithPage(w, h, quad));
    for (var i = 0; i < 4; i++) {
      expect(corners[i].$1 * w, closeTo(quad[i].$1, 20), reason: 'coin $i x');
      expect(corners[i].$2 * h, closeTo(quad[i].$2, 20), reason: 'coin $i y');
    }
  });

  test('renvoie les coins par défaut sur une image uniforme', () {
    final image = img.Image(width: 300, height: 400);
    img.fill(image, color: img.ColorRgb8(128, 128, 128));
    expect(detectCornersInImage(image), defaultCorners);
  });

  test('redresse une page inclinée en rectangle blanc', () {
    const quad = [(150, 120), (680, 180), (640, 900), (110, 850)];
    final photo = _photoWithPage(800, 1000, quad);
    final corners = [for (final (x, y) in quad) (x / 799, y / 999)];
    // On rentre un peu les coins pour ne garder que la feuille.
    final inner = [
      (corners[0].$1 + 0.02, corners[0].$2 + 0.02),
      (corners[1].$1 - 0.02, corners[1].$2 + 0.02),
      (corners[2].$1 - 0.02, corners[2].$2 - 0.02),
      (corners[3].$1 + 0.02, corners[3].$2 - 0.02),
    ];
    final page = warpPerspective(photo, inner);
    expect(page.height, greaterThan(page.width));
    var dark = 0;
    for (final px in page) {
      if (px.luminance < 200) dark++;
    }
    expect(dark / (page.width * page.height), lessThan(0.01));
  });

  test('la rotation des coins tourne la page d\'un quart de tour', () {
    final photo = _photoWithPage(400, 600, const [
      (0, 0),
      (399, 0),
      (399, 599),
      (0, 599),
    ]);
    final full = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)];
    final straight = warpPerspective(photo, full);
    final turned = warpPerspective(photo, rotateCorners(full, 1));
    expect(straight.width, 400);
    expect(straight.height, 600);
    expect(turned.width, 600);
    expect(turned.height, 400);
    expect(rotateCorners(full, 4), full);
  });

  test('le seuillage adaptatif garde le texte malgré une ombre', () {
    const w = 200, h = 100;
    final gray = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        // Papier qui s'assombrit de gauche (240) à droite (110).
        final paper = 240 - (130 * x ~/ w);
        final ink = y > 45 && y < 55 && x % 20 < 6;
        gray[y * w + x] = ink ? paper ~/ 3 : paper;
      }
    }
    final bw = adaptiveThreshold(gray, w, h);
    // Encre noire des deux côtés, papier blanc même dans l'ombre.
    expect(bw[50 * w + 2], 0);
    expect(bw[50 * w + 182], 0);
    expect(bw[10 * w + 5], 255);
    expect(bw[10 * w + 190], 255);
  });

  test('les filtres produisent une image de même taille', () {
    final photo = _photoWithPage(120, 160, const [
      (10, 10),
      (110, 10),
      (110, 150),
      (10, 150),
    ]);
    for (final f in ScanFilter.values) {
      final out = applyFilter(photo, f);
      expect(out.width, 120, reason: f.name);
      expect(out.height, 160, reason: f.name);
    }
    final gray = applyFilter(photo, ScanFilter.grayscale).getPixel(60, 80);
    expect(gray.r, gray.g);
    expect(gray.g, gray.b);
  });

  test('processPage renvoie un JPEG lisible', () {
    final photo = _photoWithPage(300, 400, const [
      (30, 30),
      (270, 30),
      (270, 370),
      (30, 370),
    ]);
    final prepared = prepareSource(img.encodeJpg(photo));
    final jpeg = processPage(prepared.jpeg, prepared.corners, 0, ScanFilter.magic);
    final decoded = img.decodeJpg(jpeg)!;
    expect(decoded.width, inInclusiveRange(200, 260));
    expect(decoded.height, inInclusiveRange(300, 360));
  });

  test('otsu sépare deux niveaux', () {
    final gray = Uint8List.fromList([
      ...List.filled(50, 30),
      ...List.filled(50, 220),
    ]);
    final t = otsuThreshold(gray);
    expect(t, inInclusiveRange(30, 219));
  });
}
