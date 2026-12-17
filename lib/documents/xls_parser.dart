import 'dart:convert';
import 'dart:typed_data';

import 'sheet_model.dart';
import 'sheet_parsers.dart' show SheetFormatException;

/// Lecture des classeurs Excel 97-2003 (.xls, format BIFF8 dans un
/// conteneur OLE2 / Compound File). Seules les valeurs sont lues :
/// texte, nombres, dates, booléens et résultats de formules.
Workbook parseXls(Uint8List bytes) {
  final cfb = CompoundFile(bytes);
  final stream = cfb.stream('Workbook');
  if (stream == null) {
    if (cfb.stream('Book') != null) {
      throw const SheetFormatException(
        'Ce fichier vient d\'une très ancienne version d\'Excel (95 ou avant), '
        'qui n\'est pas prise en charge. Enregistrez-le au format .xlsx.',
      );
    }
    if (cfb.stream('EncryptedPackage') != null) {
      throw const SheetFormatException(
        'Ce classeur est protégé par un mot de passe et ne peut pas être ouvert.',
      );
    }
    throw const SheetFormatException(
      'Ce fichier n\'est pas un classeur Excel.',
    );
  }
  return _BiffReader(stream).read();
}

// ------------------------------------------------------------------ OLE2

/// Lecteur minimal de fichiers Compound File Binary (OLE2).
class CompoundFile {
  CompoundFile(this._b) : _d = ByteData.sublistView(_b) {
    if (_b.length < 512) {
      throw const SheetFormatException('Fichier Excel tronqué.');
    }
    _sectorSize = 1 << _d.getUint16(0x1E, Endian.little);
    _miniSectorSize = 1 << _d.getUint16(0x20, Endian.little);
    _miniCutoff = _d.getUint32(0x38, Endian.little);
    _readFat();
    _readDirectory();
  }

  static const _endOfChain = 0xFFFFFFFE;
  static const _free = 0xFFFFFFFF;

  final Uint8List _b;
  final ByteData _d;
  late final int _sectorSize;
  late final int _miniSectorSize;
  late final int _miniCutoff;
  final _fat = <int>[];
  final _miniFat = <int>[];
  final _entries = <String, (int start, int size)>{};
  Uint8List _miniStream = Uint8List(0);

  int _offset(int sector) => (sector + 1) * _sectorSize;

  int _u32(int off) =>
      off + 4 <= _b.length ? _d.getUint32(off, Endian.little) : _endOfChain;

  void _readFat() {
    final fatSectors = <int>[];
    for (var i = 0; i < 109; i++) {
      final s = _u32(0x4C + i * 4);
      if (s == _free || s == _endOfChain) break;
      fatSectors.add(s);
    }
    var difat = _u32(0x44);
    final perSector = _sectorSize ~/ 4;
    var guard = 0;
    while (difat != _endOfChain && difat != _free && guard++ < 100000) {
      final off = _offset(difat);
      for (var i = 0; i < perSector - 1; i++) {
        final s = _u32(off + i * 4);
        if (s != _free && s != _endOfChain) fatSectors.add(s);
      }
      difat = _u32(off + (perSector - 1) * 4);
    }
    for (final s in fatSectors) {
      final off = _offset(s);
      for (var i = 0; i < perSector; i++) {
        _fat.add(_u32(off + i * 4));
      }
    }
  }

  /// Chaîne de secteurs à partir de [start] (protégée contre les boucles).
  List<int> _chain(int start, List<int> table) {
    final out = <int>[];
    var s = start;
    final seen = <int>{};
    while (s != _endOfChain && s != _free && s < table.length && seen.add(s)) {
      out.add(s);
      s = table[s];
    }
    return out;
  }

  Uint8List _readChain(int start, int size) {
    final out = BytesBuilder(copy: false);
    for (final s in _chain(start, _fat)) {
      final off = _offset(s);
      if (off >= _b.length) break;
      final end = (off + _sectorSize).clamp(0, _b.length);
      out.add(Uint8List.sublistView(_b, off, end));
    }
    final data = out.takeBytes();
    return size < data.length ? Uint8List.sublistView(data, 0, size) : data;
  }

  void _readDirectory() {
    final dir = _readChain(_u32(0x30), 1 << 30);
    final dd = ByteData.sublistView(dir);
    for (var off = 0; off + 128 <= dir.length; off += 128) {
      final nameLen = dd.getUint16(off + 0x40, Endian.little);
      final type = dir[off + 0x42];
      if (type == 0 || nameLen < 2 || nameLen > 64) continue;
      final units = <int>[
        for (var i = 0; i < (nameLen - 2) ~/ 2; i++)
          dd.getUint16(off + i * 2, Endian.little),
      ];
      final name = String.fromCharCodes(units);
      final start = dd.getUint32(off + 0x74, Endian.little);
      final size = dd.getUint32(off + 0x78, Endian.little);
      if (type == 5) {
        // Entrée racine : contient le mini-flux.
        _miniStream = _readChain(start, size);
        final miniFatStart = _u32(0x3C);
        final mf = _readChain(miniFatStart, 1 << 30);
        final mfd = ByteData.sublistView(mf);
        for (var i = 0; i + 4 <= mf.length; i += 4) {
          _miniFat.add(mfd.getUint32(i, Endian.little));
        }
      } else if (type == 2) {
        _entries.putIfAbsent(name, () => (start, size));
      }
    }
  }

  /// Contenu d'un flux par son nom, ou null.
  Uint8List? stream(String name) {
    final e = _entries[name];
    if (e == null) return null;
    final (start, size) = e;
    if (size >= _miniCutoff) return _readChain(start, size);
    final out = BytesBuilder(copy: false);
    for (final s in _chain(start, _miniFat)) {
      final off = s * _miniSectorSize;
      if (off >= _miniStream.length) break;
      final end = (off + _miniSectorSize).clamp(0, _miniStream.length);
      out.add(Uint8List.sublistView(_miniStream, off, end));
    }
    final data = out.takeBytes();
    return size < data.length ? Uint8List.sublistView(data, 0, size) : data;
  }
}

// ------------------------------------------------------------------ BIFF

class _Record {
  _Record(this.type, this.data, this.offset);

  final int type;
  final Uint8List data;
  final int offset;

  ByteData get bd => ByteData.sublistView(data);
  int u16(int o) => o + 2 <= data.length ? bd.getUint16(o, Endian.little) : 0;
  int u32(int o) => o + 4 <= data.length ? bd.getUint32(o, Endian.little) : 0;
}

class _BiffReader {
  _BiffReader(this._s);

  static const _bof = 0x0809,
      _eof = 0x000A,
      _filepass = 0x002F,
      _boundsheet = 0x0085,
      _sst = 0x00FC,
      _continue = 0x003C,
      _format = 0x041E,
      _xf = 0x00E0,
      _datemode = 0x0022,
      _labelsst = 0x00FD,
      _label = 0x0204,
      _number = 0x0203,
      _rk = 0x027E,
      _mulrk = 0x00BD,
      _boolerr = 0x0205,
      _formula = 0x0006,
      _string = 0x0207,
      _rstring = 0x00D6;

  final Uint8List _s;
  final _sst_ = <String>[];
  final _formats = <int, String>{};
  final _xfStyles = <NumberStyle>[];
  final _xfFormatIds = <int>[];
  var _date1904 = false;

  _Record? _recordAt(int off) {
    if (off + 4 > _s.length) return null;
    final type = _s[off] | (_s[off + 1] << 8);
    final len = _s[off + 2] | (_s[off + 3] << 8);
    final end = (off + 4 + len).clamp(0, _s.length);
    return _Record(type, Uint8List.sublistView(_s, off + 4, end), off);
  }

  Workbook read() {
    final first = _recordAt(0);
    if (first == null || first.type != _bof) {
      throw const SheetFormatException('Classeur Excel illisible.');
    }
    final version = first.u16(0);
    if (version != 0x0600) {
      throw const SheetFormatException(
        'Ce fichier vient d\'une très ancienne version d\'Excel, qui n\'est '
        'pas prise en charge. Enregistrez-le au format .xlsx.',
      );
    }

    // Flux global : feuilles, chaînes partagées, formats.
    final sheets = <(String, int)>[];
    var off = 0;
    while (true) {
      final r = _recordAt(off);
      if (r == null) break;
      off += 4 + r.data.length;
      switch (r.type) {
        case _filepass:
          throw const SheetFormatException(
            'Ce classeur est protégé par un mot de passe et ne peut pas être ouvert.',
          );
        case _boundsheet:
          final pos = r.u32(0);
          final kind = r.data.length > 5 ? r.data[5] : 0;
          final name = _shortString(r.data, 6);
          if (kind == 0) sheets.add((name, pos));
        case _sst:
          // Rassemble le SST et ses CONTINUE.
          final segments = <Uint8List>[r.data];
          while (true) {
            final c = _recordAt(off);
            if (c == null || c.type != _continue) break;
            segments.add(c.data);
            off += 4 + c.data.length;
          }
          _readSst(segments);
        case _format:
          final id = r.u16(0);
          _formats[id] = _unicodeString(r.data, 2).$1;
        case _xf:
          _xfFormatIds.add(r.u16(2));
        case _datemode:
          _date1904 = r.u16(0) == 1;
        case _eof:
          off = -1;
      }
      if (off < 0) break;
    }
    for (final id in _xfFormatIds) {
      _xfStyles.add(numberStyleFor(id, _formats[id]));
    }

    final out = <Sheet>[
      for (final (name, pos) in sheets) _readSheet(name, pos),
    ];
    if (out.isEmpty) {
      throw const SheetFormatException(
        'Le classeur ne contient aucune feuille.',
      );
    }
    return Workbook(out);
  }

  Sheet _readSheet(String name, int pos) {
    final b = SheetBuilder(name);
    var off = pos;
    var depth = 0;
    (int, int)? pendingStringCell;
    while (true) {
      final r = _recordAt(off);
      if (r == null) break;
      off += 4 + r.data.length;
      switch (r.type) {
        case _bof:
          depth++;
        case _eof:
          depth--;
          if (depth <= 0) return b.build();
        case _labelsst when depth == 1:
          final i = r.u32(6);
          b.set(r.u16(0), r.u16(2), i < _sst_.length ? _sst_[i] : '');
        case (_label || _rstring) when depth == 1:
          b.set(r.u16(0), r.u16(2), _unicodeString(r.data, 6).$1);
        case _number when depth == 1:
          final v = r.data.length >= 14
              ? r.bd.getFloat64(6, Endian.little)
              : 0.0;
          b.set(r.u16(0), r.u16(2), _num(v, r.u16(4)));
        case _rk when depth == 1:
          b.set(r.u16(0), r.u16(2), _num(_rkValue(r.u32(6)), r.u16(4)));
        case _mulrk when depth == 1:
          final row = r.u16(0);
          final first = r.u16(2);
          final count = (r.data.length - 6) ~/ 6;
          for (var k = 0; k < count; k++) {
            final o = 4 + k * 6;
            b.set(row, first + k, _num(_rkValue(r.u32(o + 2)), r.u16(o)));
          }
        case _boolerr when depth == 1:
          final v = r.data.length > 6 ? r.data[6] : 0;
          final isError = r.data.length > 7 && r.data[7] == 1;
          b.set(
            r.u16(0),
            r.u16(2),
            isError ? _errorText(v) : (v == 1 ? 'VRAI' : 'FAUX'),
          );
        case _formula when depth == 1:
          final row = r.u16(0), col = r.u16(2);
          if (r.data.length < 14) break;
          if (r.data[12] == 0xFF && r.data[13] == 0xFF) {
            switch (r.data[6]) {
              case 0:
                pendingStringCell = (row, col); // valeur dans STRING
              case 1:
                b.set(row, col, r.data[8] == 1 ? 'VRAI' : 'FAUX');
              case 2:
                b.set(row, col, _errorText(r.data[8]));
            }
          } else {
            b.set(row, col, _num(r.bd.getFloat64(6, Endian.little), r.u16(4)));
          }
        case _string when depth == 1:
          final cell = pendingStringCell;
          if (cell != null) {
            b.set(cell.$1, cell.$2, _unicodeString(r.data, 0).$1);
            pendingStringCell = null;
          }
      }
    }
    return b.build();
  }

  String _num(double v, int xf) => formatNumber(
    v,
    xf < _xfStyles.length ? _xfStyles[xf] : NumberStyle.general,
    date1904: _date1904,
  );

  static double _rkValue(int rk) {
    double v;
    if (rk & 0x02 != 0) {
      v = (rk >> 2).toSigned(30).toDouble();
    } else {
      final bd = ByteData(8)..setUint32(4, rk & 0xFFFFFFFC, Endian.little);
      v = bd.getFloat64(0, Endian.little);
    }
    return rk & 0x01 != 0 ? v / 100 : v;
  }

  static String _errorText(int code) => switch (code) {
    0x00 => '#NULL!',
    0x07 => '#DIV/0!',
    0x0F => '#VALUE!',
    0x17 => '#REF!',
    0x1D => '#NAME?',
    0x24 => '#NUM!',
    0x2A => '#N/A',
    _ => '#ERREUR',
  };

  /// ShortXLUnicodeString : longueur sur 1 octet.
  static String _shortString(Uint8List d, int o) {
    if (o + 2 > d.length) return '';
    final cch = d[o];
    final wide = d[o + 1] & 1 != 0;
    return _chars(d, o + 2, cch, wide);
  }

  /// XLUnicodeString : longueur sur 2 octets. Renvoie (texte, octets lus).
  static (String, int) _unicodeString(Uint8List d, int o) {
    if (o + 3 > d.length) return ('', 0);
    final cch = d[o] | (d[o + 1] << 8);
    final flags = d[o + 2];
    final wide = flags & 1 != 0;
    var p = o + 3;
    var runs = 0, ext = 0;
    if (flags & 0x08 != 0) {
      runs = d[p] | (d[p + 1] << 8);
      p += 2;
    }
    if (flags & 0x04 != 0) {
      ext = ByteData.sublistView(d).getUint32(p, Endian.little);
      p += 4;
    }
    final text = _chars(d, p, cch, wide);
    p += cch * (wide ? 2 : 1) + runs * 4 + ext;
    return (text, p - o);
  }

  static String _chars(Uint8List d, int o, int count, bool wide) {
    final end = (o + count * (wide ? 2 : 1)).clamp(0, d.length);
    if (!wide) {
      return latin1.decode(Uint8List.sublistView(d, o.clamp(0, end), end));
    }
    final units = <int>[];
    for (var i = o; i + 1 < end; i += 2) {
      units.add(d[i] | (d[i + 1] << 8));
    }
    return String.fromCharCodes(units);
  }

  /// Table des chaînes partagées, qui peut s'étendre sur plusieurs CONTINUE.
  /// Quand des caractères sont coupés, le segment suivant commence par un
  /// octet d'options qui redonne la largeur des caractères.
  void _readSst(List<Uint8List> segments) {
    var seg = 0, pos = 8;
    final total = segments.first.length >= 8
        ? ByteData.sublistView(segments.first).getUint32(4, Endian.little)
        : 0;

    bool ensure() {
      while (seg < segments.length && pos >= segments[seg].length) {
        seg++;
        pos = 0;
      }
      return seg < segments.length;
    }

    int byte() {
      if (!ensure()) throw const FormatException('SST');
      return segments[seg][pos++];
    }

    int u16() => byte() | (byte() << 8);
    int u32() => u16() | (u16() << 16);

    void skip(int n) {
      while (n > 0) {
        if (!ensure()) return;
        final avail = segments[seg].length - pos;
        final step = n < avail ? n : avail;
        pos += step;
        n -= step;
      }
    }

    try {
      for (var i = 0; i < total; i++) {
        final cch = u16();
        final flags = byte();
        var wide = flags & 1 != 0;
        final runs = flags & 0x08 != 0 ? u16() : 0;
        final ext = flags & 0x04 != 0 ? u32() : 0;
        final units = <int>[];
        var remaining = cch;
        while (remaining > 0) {
          if (pos >= segments[seg].length) {
            // Nouveau segment : octet d'options pour la suite des caractères.
            seg++;
            pos = 0;
            if (seg >= segments.length) break;
            wide = segments[seg][pos++] & 1 != 0;
          }
          final s = segments[seg];
          if (wide) {
            if (pos + 1 >= s.length) {
              pos = s.length;
              continue;
            }
            units.add(s[pos] | (s[pos + 1] << 8));
            pos += 2;
          } else {
            units.add(s[pos]);
            pos += 1;
          }
          remaining--;
        }
        _sst_.add(String.fromCharCodes(units));
        skip(runs * 4 + ext);
      }
    } on FormatException {
      // SST tronqué : on garde ce qui a été lu.
    }
  }
}
