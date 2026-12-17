import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

/// Miniatures de la première page des PDF, rendues une seule fois puis
/// gardées en PNG sur le disque. Un seul PDF est ouvert à la fois, et il est
/// refermé tout de suite : l'accueil ne garde aucun document en mémoire.
class ThumbnailService {
  ThumbnailService._();

  static final instance = ThumbnailService._();

  static const width = 240;

  Directory? _dir;
  final _pending = <String, Completer<File?>>{};
  Future<void> _queue = Future.value();

  Future<Directory> _directory() async {
    return _dir ??= await Directory(
      p.join((await getApplicationSupportDirectory()).path, 'thumbs'),
    ).create(recursive: true);
  }

  /// Préfixe stable d'une exécution à l'autre (hachage FNV-1a 32 bits du chemin).
  String _prefix(String pdfPath) {
    var h = 0x811C9DC5;
    for (final c in pdfPath.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
    }
    return '${h.toRadixString(16)}_';
  }

  /// Fichier PNG de la miniature (généré si besoin), ou null en cas d'échec.
  Future<File?> thumbnailFor(String pdfPath) async {
    final source = File(pdfPath);
    if (!await source.exists()) return null;
    // La taille fait partie du nom : un fichier remplacé aura une nouvelle miniature.
    final name = '${_prefix(pdfPath)}${await source.length()}.png';
    final file = File(p.join((await _directory()).path, name));
    if (await file.exists()) return file;
    final existing = _pending[pdfPath];
    if (existing != null) return existing.future;
    final completer = Completer<File?>();
    _pending[pdfPath] = completer;
    // File d'attente : un rendu à la fois.
    _queue = _queue.then((_) async {
      File? result;
      try {
        result = await _render(pdfPath, file);
      } catch (e) {
        debugPrint('Miniature impossible pour $pdfPath : $e');
      }
      _pending.remove(pdfPath);
      completer.complete(result);
    });
    return completer.future;
  }

  Future<File?> _render(String pdfPath, File target) async {
    if (!await File(pdfPath).exists()) return null;
    final doc = await PdfDocument.openFile(pdfPath);
    try {
      if (doc.pages.isEmpty) return null;
      final page = doc.pages.first;
      final h = (width * page.height / page.width).round().clamp(1, width * 3);
      final rendered = await page.render(
        width: width,
        height: h,
        fullWidth: width.toDouble(),
        fullHeight: h.toDouble(),
        backgroundColor: 0xFFFFFFFF,
      );
      if (rendered == null) return null;
      try {
        final image = await rendered.createImage();
        try {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          if (png == null) return null;
          await target.writeAsBytes(png.buffer.asUint8List(), flush: true);
          return target;
        } finally {
          image.dispose();
        }
      } finally {
        rendered.dispose();
      }
    } finally {
      await doc.dispose();
    }
  }

  /// Supprime la miniature d'un document retiré.
  Future<void> delete(String pdfPath) async {
    try {
      final prefix = _prefix(pdfPath);
      await for (final f in (await _directory()).list()) {
        if (p.basename(f.path).startsWith(prefix)) await f.delete();
      }
    } catch (_) {}
  }
}
