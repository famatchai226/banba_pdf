import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/doc_entry.dart';

/// Persistance locale : liste des PDF (JSON) et préférences.
class StorageService {
  StorageService(this._prefs);

  static const _entriesKey = 'pdf_entries';
  static const _darkModeKey = 'dark_mode';
  static const _invertPagesKey = 'invert_pages';
  static const _textScaleKey = 'text_scale';

  final SharedPreferences _prefs;

  static Future<StorageService> create() async =>
      StorageService(await SharedPreferences.getInstance());

  List<DocEntry> loadEntries() {
    final raw = _prefs.getString(_entriesKey);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => DocEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveEntries(List<DocEntry> entries) => _prefs.setString(
    _entriesKey,
    jsonEncode(entries.map((e) => e.toJson()).toList()),
  );

  bool get darkMode => _prefs.getBool(_darkModeKey) ?? false;
  Future<void> setDarkMode(bool v) => _prefs.setBool(_darkModeKey, v);

  bool get invertPages => _prefs.getBool(_invertPagesKey) ?? false;
  Future<void> setInvertPages(bool v) => _prefs.setBool(_invertPagesKey, v);

  double get textScale => _prefs.getDouble(_textScaleKey) ?? 1.0;
  Future<void> setTextScale(double v) => _prefs.setDouble(_textScaleKey, v);

  /// Copie le fichier choisi dans le dossier privé de l'application, pour qu'il
  /// reste lisible depuis les récents même si le cache du sélecteur est vidé.
  static Future<String> importFile(String sourcePath, String name) async {
    final dir = Directory(
      p.join((await getApplicationDocumentsDirectory()).path, 'pdfs'),
    );
    await dir.create(recursive: true);
    final target = p.join(dir.path, name);
    if (p.equals(sourcePath, target)) return target;
    // Même nom et même taille : fichier déjà importé, pas besoin de recopier.
    final existing = File(target);
    if (await existing.exists() &&
        await existing.length() == await File(sourcePath).length()) {
      return target;
    }
    await File(sourcePath).copy(target);
    return target;
  }
}
