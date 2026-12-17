import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Filtre appliqué à une page scannée.
enum ScanFilter { original, magic, grayscale, blackWhite }

const scanFilterLabels = {
  ScanFilter.original: 'Original',
  ScanFilter.magic: 'Magique',
  ScanFilter.grayscale: 'Gris',
  ScanFilter.blackWhite: 'N&B',
};

/// Un coin, en coordonnées normalisées (0 à 1) dans l'image.
typedef Pt = (double, double);

/// Les 4 coins d'une page : haut-gauche, haut-droit, bas-droit, bas-gauche.
typedef Corners = List<Pt>;

const Corners defaultCorners = [
  (0.05, 0.05),
  (0.95, 0.05),
  (0.95, 0.95),
  (0.05, 0.95),
];

/// Taille maximale (plus grand côté) des photos conservées.
const sourceMaxSide = 2400;

/// Taille maximale (plus grand côté) des pages traitées.
const pageMaxSide = 2000;

/// Résultat de [prepareSource].
class PreparedSource {
  const PreparedSource(this.jpeg, this.corners);
  final Uint8List jpeg;
  final Corners corners;
}

/// Décode une photo, applique son orientation EXIF, la réduit à
/// [sourceMaxSide] et devine les coins de la page.
/// À lancer dans un isolate (`compute`).
PreparedSource prepareSource(Uint8List bytes) {
  var image = img.decodeImage(bytes);
  if (image == null) throw const FormatException('Image illisible');
  image = img.bakeOrientation(image);
  final longest = math.max(image.width, image.height);
  if (longest > sourceMaxSide) {
    image = image.width >= image.height
        ? img.copyResize(image, width: sourceMaxSide)
        : img.copyResize(image, height: sourceMaxSide);
  }
  return PreparedSource(
    img.encodeJpg(image, quality: 90),
    detectCornersInImage(image),
  );
}

/// [detectCornersInImage] sur un JPEG. À lancer dans un isolate.
Corners detectCorners(Uint8List jpeg) {
  final image = img.decodeImage(jpeg);
  return image == null ? defaultCorners : detectCornersInImage(image);
}

/// Devine les coins d'une page claire posée sur un fond plus sombre.
///
/// Méthode : image réduite en niveaux de gris, floutée, seuillée par Otsu ;
/// on garde la plus grande zone claire et ses 4 points extrêmes.
/// Renvoie [defaultCorners] si rien de plausible n'est trouvé.
Corners detectCornersInImage(img.Image image) {
  const side = 256;
  final small = image.width >= image.height
      ? img.copyResize(image, width: side)
      : img.copyResize(image, height: side);
  final w = small.width, h = small.height;
  var gray = _luminance(small);
  gray = _boxBlur(_boxBlur(gray, w, h, 2), w, h, 2);
  final t = otsuThreshold(gray);

  // Plus grande composante claire (4-connexe).
  final label = Int32List(w * h);
  final stack = Int32List(w * h);
  var bestLabel = 0, bestSize = 0, current = 0;
  for (var start = 0; start < w * h; start++) {
    if (label[start] != 0 || gray[start] <= t) continue;
    current++;
    var size = 0, top = 0;
    stack[top++] = start;
    label[start] = current;
    while (top > 0) {
      final i = stack[--top];
      size++;
      final x = i % w, y = i ~/ w;
      void visit(int j) {
        if (label[j] == 0 && gray[j] > t) {
          label[j] = current;
          stack[top++] = j;
        }
      }

      if (x > 0) visit(i - 1);
      if (x < w - 1) visit(i + 1);
      if (y > 0) visit(i - w);
      if (y < h - 1) visit(i + w);
    }
    if (size > bestSize) {
      bestSize = size;
      bestLabel = current;
    }
  }
  final ratio = bestSize / (w * h);
  if (bestLabel == 0 || ratio < 0.12 || ratio > 0.97) return defaultCorners;

  // Points extrêmes : haut-gauche = min(x+y), bas-droit = max(x+y),
  // haut-droit = max(x-y), bas-gauche = min(x-y).
  var tl = 0, br = 0, tr = 0, bl = 0;
  var minSum = 1 << 30, maxSum = -1, maxDiff = -(1 << 30), minDiff = 1 << 30;
  for (var i = 0; i < w * h; i++) {
    if (label[i] != bestLabel) continue;
    final x = i % w, y = i ~/ w;
    final s = x + y, d = x - y;
    if (s < minSum) (minSum, tl) = (s, i);
    if (s > maxSum) (maxSum, br) = (s, i);
    if (d > maxDiff) (maxDiff, tr) = (d, i);
    if (d < minDiff) (minDiff, bl) = (d, i);
  }
  Pt norm(int i) => ((i % w) / (w - 1), (i ~/ w) / (h - 1));
  final corners = [norm(tl), norm(tr), norm(br), norm(bl)];
  if (quadArea(corners) < 0.1) return defaultCorners;
  return corners;
}

/// Aire du quadrilatère (coordonnées normalisées), formule du lacet.
double quadArea(Corners c) {
  var sum = 0.0;
  for (var i = 0; i < 4; i++) {
    final (x1, y1) = c[i];
    final (x2, y2) = c[(i + 1) % 4];
    sum += x1 * y2 - x2 * y1;
  }
  return sum.abs() / 2;
}

/// Seuil d'Otsu sur des niveaux de gris 0–255.
int otsuThreshold(Uint8List gray) {
  final hist = List<int>.filled(256, 0);
  for (final g in gray) {
    hist[g]++;
  }
  final total = gray.length;
  var sumAll = 0.0;
  for (var i = 0; i < 256; i++) {
    sumAll += i * hist[i];
  }
  var sumB = 0.0, wB = 0, best = 0.0, threshold = 127;
  for (var t = 0; t < 256; t++) {
    wB += hist[t];
    if (wB == 0) continue;
    final wF = total - wB;
    if (wF == 0) break;
    sumB += t * hist[t];
    final mB = sumB / wB, mF = (sumAll - sumB) / wF;
    final between = wB * wF * (mB - mF) * (mB - mF);
    if (between > best) {
      best = between;
      threshold = t;
    }
  }
  return threshold;
}

/// Fait tourner les coins de [quarterTurns] quarts de tour dans le sens
/// horaire : la page redressée sortira tournée d'autant.
Corners rotateCorners(Corners c, int quarterTurns) {
  final k = quarterTurns % 4;
  return [for (var i = 0; i < 4; i++) c[(i - k + 4) % 4]];
}

/// Redresse la page délimitée par [corners], la tourne de [quarterTurns]
/// quarts de tour, applique [filter] et renvoie un JPEG.
/// À lancer dans un isolate (`compute`).
Uint8List processPage(
  Uint8List sourceJpeg,
  Corners corners,
  int quarterTurns,
  ScanFilter filter,
) {
  final decoded = img.decodeImage(sourceJpeg);
  if (decoded == null) throw const FormatException('Image illisible');
  final page = warpPerspective(decoded, rotateCorners(corners, quarterTurns));
  return img.encodeJpg(applyFilter(page, filter), quality: 85);
}

/// Redresse le quadrilatère [corners] (normalisés, ordre HG, HD, BD, BG)
/// en un rectangle, par homographie et interpolation bilinéaire.
img.Image warpPerspective(img.Image src, Corners corners) {
  final sw = src.width, sh = src.height;
  final p = [for (final (x, y) in corners) (x * (sw - 1), y * (sh - 1))];
  double dist(Pt a, Pt b) => math.sqrt(
    (a.$1 - b.$1) * (a.$1 - b.$1) + (a.$2 - b.$2) * (a.$2 - b.$2),
  );
  // +1 : la distance relie des centres de pixels.
  var outW = math.max(dist(p[0], p[1]), dist(p[3], p[2])) + 1;
  var outH = math.max(dist(p[0], p[3]), dist(p[1], p[2])) + 1;
  final scale = math.min(1.0, pageMaxSide / math.max(outW, outH));
  outW = math.max(1, (outW * scale).roundToDouble());
  outH = math.max(1, (outH * scale).roundToDouble());
  final ow = outW.toInt(), oh = outH.toInt();

  final h = _squareToQuad(p);
  final rgb = src.getBytes(order: img.ChannelOrder.rgb);
  final out = Uint8List(ow * oh * 3);
  var o = 0;
  for (var y = 0; y < oh; y++) {
    final v = oh == 1 ? 0.0 : y / (oh - 1);
    for (var x = 0; x < ow; x++) {
      final u = ow == 1 ? 0.0 : x / (ow - 1);
      final den = h[6] * u + h[7] * v + 1;
      var sx = (h[0] * u + h[1] * v + h[2]) / den;
      var sy = (h[3] * u + h[4] * v + h[5]) / den;
      sx = sx.clamp(0.0, sw - 1.0);
      sy = sy.clamp(0.0, sh - 1.0);
      final x0 = sx.floor(), y0 = sy.floor();
      final x1 = math.min(x0 + 1, sw - 1), y1 = math.min(y0 + 1, sh - 1);
      final fx = sx - x0, fy = sy - y0;
      final i00 = (y0 * sw + x0) * 3, i10 = (y0 * sw + x1) * 3;
      final i01 = (y1 * sw + x0) * 3, i11 = (y1 * sw + x1) * 3;
      for (var c = 0; c < 3; c++) {
        final top = rgb[i00 + c] + (rgb[i10 + c] - rgb[i00 + c]) * fx;
        final bottom = rgb[i01 + c] + (rgb[i11 + c] - rgb[i01 + c]) * fx;
        out[o++] = (top + (bottom - top) * fy).round();
      }
    }
  }
  return img.Image.fromBytes(
    width: ow,
    height: oh,
    bytes: out.buffer,
    order: img.ChannelOrder.rgb,
  );
}

/// Homographie qui envoie le carré unité (0,0) (1,0) (1,1) (0,1) sur [q]
/// (Heckbert). Renvoie [a, b, c, d, e, f, g, h] avec
/// x = (a·u + b·v + c) / (g·u + h·v + 1), y = (d·u + e·v + f) / (…).
List<double> _squareToQuad(List<Pt> q) {
  final (x0, y0) = q[0];
  final (x1, y1) = q[1];
  final (x2, y2) = q[2];
  final (x3, y3) = q[3];
  final sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3;
  if (sx.abs() < 1e-9 && sy.abs() < 1e-9) {
    return [x1 - x0, x3 - x0, x0, y1 - y0, y3 - y0, y0, 0, 0];
  }
  final dx1 = x1 - x2, dx2 = x3 - x2, dy1 = y1 - y2, dy2 = y3 - y2;
  final den = dx1 * dy2 - dx2 * dy1;
  final g = (sx * dy2 - dx2 * sy) / den;
  final hh = (dx1 * sy - sx * dy1) / den;
  return [
    x1 - x0 + g * x1,
    x3 - x0 + hh * x3,
    x0,
    y1 - y0 + g * y1,
    y3 - y0 + hh * y3,
    y0,
    g,
    hh,
  ];
}

/// Applique un filtre de scan à une image RVB.
img.Image applyFilter(img.Image page, ScanFilter filter) {
  switch (filter) {
    case ScanFilter.original:
      return page;
    case ScanFilter.grayscale:
      return _grayImage(_luminance(page), page.width, page.height);
    case ScanFilter.blackWhite:
      return _grayImage(
        adaptiveThreshold(_luminance(page), page.width, page.height),
        page.width,
        page.height,
      );
    case ScanFilter.magic:
      return _magic(page);
  }
}

/// « Magique » : étire les niveaux pour que le papier devienne blanc et
/// l'encre plus foncée, en gardant les couleurs.
img.Image _magic(img.Image page) {
  final gray = _luminance(page);
  final hist = List<int>.filled(256, 0);
  for (final g in gray) {
    hist[g]++;
  }
  int percentile(double p) {
    final target = gray.length * p;
    var acc = 0;
    for (var i = 0; i < 256; i++) {
      acc += hist[i];
      if (acc >= target) return i;
    }
    return 255;
  }

  final low = percentile(0.02);
  var high = percentile(0.75);
  if (high - low < 30) high = math.min(255, low + 30);
  final lut = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    lut[i] = (((i - low) * 255) / (high - low)).round().clamp(0, 255);
  }
  final rgb = page.getBytes(order: img.ChannelOrder.rgb);
  final out = Uint8List(rgb.length);
  for (var i = 0; i < rgb.length; i++) {
    out[i] = lut[rgb[i]];
  }
  return img.Image.fromBytes(
    width: page.width,
    height: page.height,
    bytes: out.buffer,
    order: img.ChannelOrder.rgb,
  );
}

/// Seuillage adaptatif (méthode de Bradley) : un pixel devient noir s'il est
/// nettement plus sombre que la moyenne de son voisinage. Robuste aux ombres.
Uint8List adaptiveThreshold(Uint8List gray, int w, int h) {
  final r = math.max(7, math.max(w, h) ~/ 32);
  // Image intégrale (sommes cumulées), une ligne/colonne de plus.
  final integral = Int64List((w + 1) * (h + 1));
  for (var y = 0; y < h; y++) {
    var rowSum = 0;
    for (var x = 0; x < w; x++) {
      rowSum += gray[y * w + x];
      integral[(y + 1) * (w + 1) + x + 1] =
          integral[y * (w + 1) + x + 1] + rowSum;
    }
  }
  final out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final ya = math.max(0, y - r), yb = math.min(h, y + r + 1);
    for (var x = 0; x < w; x++) {
      final xa = math.max(0, x - r), xb = math.min(w, x + r + 1);
      final count = (xb - xa) * (yb - ya);
      final sum =
          integral[yb * (w + 1) + xb] -
          integral[ya * (w + 1) + xb] -
          integral[yb * (w + 1) + xa] +
          integral[ya * (w + 1) + xa];
      out[y * w + x] = gray[y * w + x] * count * 100 < sum * 88 ? 0 : 255;
    }
  }
  return out;
}

Uint8List _luminance(img.Image image) {
  final rgb = image.getBytes(order: img.ChannelOrder.rgb);
  final out = Uint8List(image.width * image.height);
  for (var i = 0, j = 0; i < out.length; i++, j += 3) {
    out[i] = (77 * rgb[j] + 150 * rgb[j + 1] + 29 * rgb[j + 2]) >> 8;
  }
  return out;
}

img.Image _grayImage(Uint8List gray, int w, int h) {
  final rgb = Uint8List(w * h * 3);
  for (var i = 0, j = 0; i < gray.length; i++, j += 3) {
    rgb[j] = rgb[j + 1] = rgb[j + 2] = gray[i];
  }
  return img.Image.fromBytes(
    width: w,
    height: h,
    bytes: rgb.buffer,
    order: img.ChannelOrder.rgb,
  );
}

/// Flou par moyenne horizontale puis verticale, de rayon [r].
Uint8List _boxBlur(Uint8List src, int w, int h, int r) {
  final tmp = Uint8List(w * h), out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var sum = 0, n = 0;
      for (var k = math.max(0, x - r); k <= math.min(w - 1, x + r); k++) {
        sum += src[y * w + k];
        n++;
      }
      tmp[y * w + x] = sum ~/ n;
    }
  }
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var sum = 0, n = 0;
      for (var k = math.max(0, y - r); k <= math.min(h - 1, y + r); k++) {
        sum += tmp[k * w + x];
        n++;
      }
      out[y * w + x] = sum ~/ n;
    }
  }
  return out;
}
