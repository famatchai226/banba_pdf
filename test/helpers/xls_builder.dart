import 'dart:convert';
import 'dart:typed_data';

// --------------------------------------------------- fabrique de .xls (BIFF8)

class _Biff {
  final _b = BytesBuilder();
  int get length => _b.length;

  void record(int type, List<int> data) {
    _b.add([type & 0xFF, type >> 8, data.length & 0xFF, data.length >> 8]);
    _b.add(data);
  }

  Uint8List bytes() => _b.toBytes();
}

List<int> u16(int v) => [v & 0xFF, (v >> 8) & 0xFF];
List<int> u32(int v) => [...u16(v & 0xFFFF), ...u16((v >> 16) & 0xFFFF)];
List<int> f64(double v) =>
    (ByteData(8)..setFloat64(0, v, Endian.little)).buffer.asUint8List();
List<int> cell(int row, int col, int xf) => [
  ...u16(row),
  ...u16(col),
  ...u16(xf),
];

/// Classeur .xls minimal : une feuille « Données ».
Uint8List buildXls() {
  // Flux global, puis feuille ; la position de la feuille est corrigée ensuite.
  final globals = _Biff()
    ..record(0x0809, [
      ...u16(0x0600),
      ...u16(0x0005),
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
    ]);
  final boundsheetAt = globals.length;
  final sheetName = 'Données';
  final boundsheet = [
    ...u32(0), 0, 0, // position (corrigée), visible, feuille de calcul
    sheetName.length, 0, ...latin1.encode(sheetName),
  ];
  globals.record(0x0085, boundsheet);
  // XF 0 : général ; XF 1 : date (format 14).
  globals.record(0x00E0, [...u16(0), ...u16(0), ...List.filled(16, 0)]);
  globals.record(0x00E0, [...u16(0), ...u16(14), ...List.filled(16, 0)]);
  // SST : « Nom », puis « abcdef » coupé par un CONTINUE (suite en UTF-16).
  globals.record(0x00FC, [
    ...u32(2),
    ...u32(2),
    ...u16(3),
    0,
    ...latin1.encode('Nom'),
    ...u16(6),
    0,
    ...latin1.encode('abc'),
  ]);
  globals.record(0x003C, [
    1,
    ...utf8.encode('d'),
    0,
    ...utf8.encode('e'),
    0,
    ...utf8.encode('f'),
    0,
  ]);
  globals.record(0x000A, []);

  final sheetPos = globals.length;
  final sheet = _Biff()
    ..record(0x0809, [
      ...u16(0x0600),
      ...u16(0x0010),
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
    ])
    ..record(0x00FD, [...cell(0, 0, 0), ...u32(0)]) // A1 = SST[0]
    ..record(0x00FD, [...cell(0, 1, 0), ...u32(1)]) // B1 = SST[1]
    ..record(0x0203, [...cell(1, 0, 0), ...f64(3.5)]) // A2 = 3.5
    ..record(0x027E, [...cell(1, 1, 0), ...u32((42 << 2) | 2)]) // B2 = 42
    ..record(0x00BD, [
      // A3..B3 : MULRK 1,23 (100×1,23 /100) et date
      ...u16(2), ...u16(0),
      ...u16(0), ...u32((123 << 2) | 3),
      ...u16(1), ...u32((45292 << 2) | 2),
      ...u16(1),
    ])
    ..record(0x0006, [
      ...cell(3, 0, 0),
      0,
      0,
      0,
      0,
      0,
      0,
      0xFF,
      0xFF,
      0,
      0,
      0,
      0,
      0,
      0,
    ]) // A4 formule texte
    ..record(0x0207, [...u16(4), 0, ...latin1.encode('calc')])
    ..record(0x0205, [...cell(3, 1, 0), 1, 0]) // B4 = VRAI
    ..record(0x000A, []);

  final stream = BytesBuilder()
    ..add(globals.bytes())
    ..add(sheet.bytes());
  final wb = stream.toBytes();
  // Corrige la position de la feuille dans BOUNDSHEET.
  ByteData.sublistView(wb).setUint32(boundsheetAt + 4, sheetPos, Endian.little);

  // Rembourre au-delà de 4096 octets (pas de mini-flux) et à un multiple de 512.
  final size = wb.length < 4096 ? 4096 : wb.length;
  final padded = Uint8List(((size + 511) ~/ 512) * 512)..setAll(0, wb);
  return _cfb(padded, wb.length < 4096 ? 4096 : wb.length);
}

/// Conteneur OLE2 : en-tête, secteur 0 = FAT, secteur 1 = répertoire, puis le flux.
Uint8List _cfb(Uint8List stream, int streamSize) {
  const ss = 512;
  final streamSectors = stream.length ~/ ss;
  final out = Uint8List(ss * (3 + streamSectors));
  final d = ByteData.sublistView(out);
  out.setAll(0, [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]);
  d.setUint16(0x18, 0x3E, Endian.little);
  d.setUint16(0x1A, 3, Endian.little);
  d.setUint16(0x1C, 0xFFFE, Endian.little);
  d.setUint16(0x1E, 9, Endian.little);
  d.setUint16(0x20, 6, Endian.little);
  d.setUint32(0x2C, 1, Endian.little);
  d.setUint32(0x30, 1, Endian.little);
  d.setUint32(0x38, 4096, Endian.little);
  d.setUint32(0x3C, 0xFFFFFFFE, Endian.little);
  d.setUint32(0x44, 0xFFFFFFFE, Endian.little);
  for (var i = 0; i < 109; i++) {
    d.setUint32(0x4C + i * 4, i == 0 ? 0 : 0xFFFFFFFF, Endian.little);
  }
  // FAT (secteur 0).
  const fat = ss;
  for (var i = 0; i < ss ~/ 4; i++) {
    d.setUint32(fat + i * 4, 0xFFFFFFFF, Endian.little);
  }
  d.setUint32(fat, 0xFFFFFFFD, Endian.little);
  d.setUint32(fat + 4, 0xFFFFFFFE, Endian.little);
  for (var k = 0; k < streamSectors; k++) {
    final sector = 2 + k;
    d.setUint32(
      fat + sector * 4,
      k == streamSectors - 1 ? 0xFFFFFFFE : sector + 1,
      Endian.little,
    );
  }
  // Répertoire (secteur 1).
  void entry(int index, String name, int type, int start, int size) {
    final o = 2 * ss + index * 128;
    for (var i = 0; i < name.length; i++) {
      d.setUint16(o + i * 2, name.codeUnitAt(i), Endian.little);
    }
    d.setUint16(o + 0x40, (name.length + 1) * 2, Endian.little);
    out[o + 0x42] = type;
    d.setUint32(o + 0x74, start, Endian.little);
    d.setUint32(o + 0x78, size, Endian.little);
  }

  entry(0, 'Root Entry', 5, 0xFFFFFFFE, 0);
  entry(1, 'Workbook', 2, 2, streamSize);
  out.setAll(3 * ss, stream);
  return out;
}
