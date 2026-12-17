import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/doc_entry.dart';
import '../services/storage_service.dart';

/// Bibliothèque : fichiers récents, dernière page lue, marque-pages.
///
/// Les changements de position (page, ligne) sont fréquents pendant la
/// lecture : ils sont gardés en mémoire et enregistrés au plus toutes les
/// [saveDelay], sans reconstruire l'interface. Appeler [flush] en quittant
/// un lecteur.
class LibraryController extends ChangeNotifier {
  LibraryController(this._storage, {this.onRemoved})
    : _entries = _storage.loadEntries() {
    _sort();
  }

  static const saveDelay = Duration(milliseconds: 500);

  /// Appelé avec le chemin d'une entrée retirée (nettoyage des miniatures).
  final void Function(String path)? onRemoved;
  Timer? _saveTimer;

  static const maxRecents = 20;

  final StorageService _storage;
  final List<DocEntry> _entries;

  List<DocEntry> get recents => List.unmodifiable(_entries);

  /// Récents dont le nom contient [query] (sans tenir compte de la casse).
  List<DocEntry> search(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return recents;
    return _entries.where((e) => e.name.toLowerCase().contains(q)).toList();
  }

  DocEntry? find(String path) {
    for (final e in _entries) {
      if (e.path == path) return e;
    }
    return null;
  }

  /// Enregistre l'ouverture d'un fichier et le place en tête des récents.
  DocEntry open(String path, String name) {
    final entry = find(path) ?? DocEntry(path: path, name: name);
    entry.lastOpened = DateTime.now();
    if (!_entries.contains(entry)) _entries.add(entry);
    _sort();
    while (_entries.length > maxRecents) {
      _entries.removeLast();
    }
    _save();
    return entry;
  }

  void updateLastPage(String path, int page) {
    final entry = find(path);
    if (entry == null || entry.lastPage == page) return;
    entry.lastPage = page;
    _scheduleSave();
  }

  /// Position dans un tableur : feuille [section] et ligne [row] (1-based).
  void updatePosition(String path, int row, int section) {
    final entry = find(path);
    if (entry == null ||
        (entry.lastPage == row && entry.lastSection == section)) {
      return;
    }
    entry
      ..lastPage = row
      ..lastSection = section;
    _scheduleSave();
  }

  /// Enregistre tout de suite les positions en attente et met l'interface à jour.
  void flush() => _save();

  void _scheduleSave() {
    _saveTimer ??= Timer(saveDelay, () {
      _saveTimer = null;
      _storage.saveEntries(_entries);
    });
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }

  void updatePageCount(String path, int count) {
    final entry = find(path);
    if (entry == null || entry.pageCount == count) return;
    entry.pageCount = count;
    _save();
  }

  /// Ajoute ou retire un marque-page. Renvoie true si la page est désormais marquée.
  bool toggleBookmark(String path, int page) {
    final entry = find(path);
    if (entry == null) return false;
    final added = !entry.bookmarks.remove(page);
    if (added) {
      entry.bookmarks
        ..add(page)
        ..sort();
    }
    _save();
    return added;
  }

  void remove(String path) {
    _entries.removeWhere((e) => e.path == path);
    onRemoved?.call(path);
    _save();
  }

  /// Retire les entrées dont le fichier n'existe plus.
  void pruneMissing() {
    final missing = _entries.where((e) => !File(e.path).existsSync()).toList();
    if (missing.isEmpty) return;
    for (final e in missing) {
      _entries.remove(e);
      onRemoved?.call(e.path);
    }
    _save();
  }

  void _sort() => _entries.sort((a, b) => b.lastOpened.compareTo(a.lastOpened));

  void _save() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _storage.saveEntries(_entries);
    notifyListeners();
  }
}
