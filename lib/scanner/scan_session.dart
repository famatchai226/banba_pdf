import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'image_processing.dart';

/// Une page en cours de scan.
class ScanPage {
  ScanPage({required this.id, required this.sourcePath, required this.corners});

  final int id;

  /// Photo préparée (orientation appliquée, réduite à [sourceMaxSide]).
  final String sourcePath;
  Corners corners;
  int quarterTurns = 0;
  ScanFilter filter = ScanFilter.magic;

  /// Page redressée et filtrée ; change de nom à chaque traitement pour que
  /// le cache d'images de Flutter ne montre pas l'ancienne version.
  String? processedPath;
  bool busy = false;
}

/// Pages d'un scan, stockées dans un dossier temporaire supprimé par
/// [dispose].
class ScanSession extends ChangeNotifier {
  ScanSession._(this.directory);

  static Future<ScanSession> create() async {
    final base = await getTemporaryDirectory();
    final dir = Directory(
      p.join(base.path, 'scan', '${DateTime.now().microsecondsSinceEpoch}'),
    );
    await dir.create(recursive: true);
    return ScanSession._(dir);
  }

  final Directory directory;
  final List<ScanPage> pages = [];
  int _nextId = 0;
  int _version = 0;
  bool _disposed = false;

  bool get isBusy => pending > 0 || pages.any((page) => page.busy);

  /// Ajoute une photo (octets JPEG/PNG bruts) : préparation, détection des
  /// coins puis traitement, le tout hors du fil d'interface.
  ///
  /// Les photos sont traitées une à une (file d'attente) : décoder plusieurs
  /// photos pleine résolution à la fois saturerait la mémoire.
  Future<ScanPage> addPhoto(Uint8List bytes) {
    final result = _queue.then((_) => _addPhoto(bytes));
    _queue = result.then((_) {}, onError: (_) {});
    pending++;
    _notify();
    return result.whenComplete(() {
      pending--;
      _notify();
    });
  }

  Future<void> _queue = Future.value();

  /// Photos en attente de préparation.
  int pending = 0;

  Future<ScanPage> _addPhoto(Uint8List bytes) async {
    if (_disposed) throw StateError('Scan annulé');
    final prepared = await compute(prepareSource, bytes);
    if (_disposed) throw StateError('Scan annulé');
    final id = _nextId++;
    final source = File(p.join(directory.path, 'src_$id.jpg'));
    await source.writeAsBytes(prepared.jpeg);
    final page = ScanPage(
      id: id,
      sourcePath: source.path,
      corners: prepared.corners,
    );
    pages.add(page);
    _notify();
    await process(page);
    return page;
  }

  /// Retraite [page] après un changement de coins, rotation ou filtre.
  Future<void> process(ScanPage page) async {
    page.busy = true;
    _notify();
    try {
      final source = await File(page.sourcePath).readAsBytes();
      final jpeg = await compute(
        _processArgs,
        (source, page.corners, page.quarterTurns, page.filter),
      );
      final out = File(
        p.join(directory.path, 'page_${page.id}_${_version++}.jpg'),
      );
      await out.writeAsBytes(jpeg);
      final old = page.processedPath;
      page.processedPath = out.path;
      if (old != null) _deleteQuietly(old);
    } finally {
      page.busy = false;
      _notify();
    }
  }

  void remove(ScanPage page) {
    pages.remove(page);
    _deleteQuietly(page.sourcePath);
    final processed = page.processedPath;
    if (processed != null) _deleteQuietly(processed);
    _notify();
  }

  /// Déplace la page [from] à la position finale [to].
  void reorder(int from, int to) {
    pages.insert(to, pages.removeAt(from));
    _notify();
  }

  List<String> get processedPaths => [
    for (final page in pages)
      if (page.processedPath != null) page.processedPath!,
  ];

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _deleteQuietly(String path) {
    File(path).delete().ignore();
  }

  @override
  void dispose() {
    _disposed = true;
    directory.delete(recursive: true).ignore();
    super.dispose();
  }
}

Uint8List _processArgs((Uint8List, Corners, int, ScanFilter) args) =>
    processPage(args.$1, args.$2, args.$3, args.$4);
