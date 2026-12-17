import 'package:banba_pdf/services/export_service.dart';
import 'package:banba_pdf/tools/ocr_service.dart';
import 'package:banba_pdf/tools/pdf_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

void main() {
  group('pages', () {
    test('moveItem déplace vers la position finale', () {
      expect(moveItem([0, 1, 2, 3], 0, 2), [1, 2, 0, 3]);
      expect(moveItem([0, 1, 2, 3], 3, 0), [3, 0, 1, 2]);
      expect(moveItem([0, 1, 2], 1, 1), [0, 1, 2]);
    });

    test('isIdentity détecte une modification', () {
      final edits = identityEdits(3);
      expect(isIdentity(edits, 3), isTrue);
      expect(isIdentity(moveItem(edits, 0, 1), 3), isFalse);
      expect(isIdentity([edits[0], edits[1]], 3), isFalse);
      expect(isIdentity([edits[0], edits[1].rotated(), edits[2]], 3), isFalse);
    });

    test('quatre rotations reviennent au départ', () {
      var e = const PageEdit(2);
      for (var i = 0; i < 4; i++) {
        e = e.rotated();
      }
      expect(e, const PageEdit(2));
      expect(const PageEdit(2).rotated().quarterTurns, 1);
    });
  });

  test('jpegSize lit la taille sans décoder', () {
    final jpeg = img.encodeJpg(img.Image(width: 321, height: 123));
    expect(jpegSize(jpeg), (321, 123));
    expect(jpegSize(img.encodePng(img.Image(width: 2, height: 2))), isNull);
  });

  test('uniquePath ajoute un numéro si le nom existe', () {
    final taken = {p.join('d', 'Scan.pdf'), p.join('d', 'Scan (2).pdf')};
    expect(uniquePath('d', 'Scan', taken.contains), p.join('d', 'Scan (3).pdf'));
    expect(uniquePath('d', 'Autre', taken.contains), p.join('d', 'Autre.pdf'));
    expect(
      uniquePath('d', 'Scan', taken.contains, ext: 'txt'),
      p.join('d', 'Scan.txt'),
    );
  });

  test('sanitizeFileName retire les caractères interdits', () {
    expect(sanitizeFileName('a/b:c?'), 'a b c');
    expect(sanitizeFileName('  '), 'Document');
  });

  test('OCR : texte natif utilisable et texte assemblé', () {
    expect(hasUsableText(null), isFalse);
    expect(hasUsableText('  \n '), isFalse);
    expect(hasUsableText('Ceci est une vraie page de texte.'), isTrue);
    const result = OcrResult([(1, ' Bonjour '), (3, 'Monde')]);
    expect(result.fullText, '— Page 1 —\nBonjour\n\n— Page 3 —\nMonde');
  });

  test('mimeFor déduit le type depuis l\'extension', () {
    expect(mimeFor('Scan.PDF'), 'application/pdf');
    expect(mimeFor('a (texte).txt'), 'text/plain');
    expect(mimeFor('inconnu'), 'application/octet-stream');
  });
}
