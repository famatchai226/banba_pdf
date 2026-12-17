import 'package:flutter/foundation.dart';

import '../services/storage_service.dart';

/// Préférences d'affichage : mode nuit, inversion des pages PDF, taille du texte.
class SettingsController extends ChangeNotifier {
  SettingsController(this._storage)
    : _darkMode = _storage.darkMode,
      _invertPages = _storage.invertPages,
      _textScale = _storage.textScale;

  final StorageService _storage;
  bool _darkMode;
  bool _invertPages;
  double _textScale;

  static const minTextScale = 0.7;
  static const maxTextScale = 2.2;

  bool get darkMode => _darkMode;
  bool get invertPages => _invertPages;

  /// Taille du texte des documents non-PDF (1.0 = normale).
  double get textScale => _textScale;

  void setTextScale(double value) {
    _textScale = value.clamp(minTextScale, maxTextScale);
    _storage.setTextScale(_textScale);
    notifyListeners();
  }

  void setDarkMode(bool value) {
    _darkMode = value;
    _storage.setDarkMode(value);
    notifyListeners();
  }

  void setInvertPages(bool value) {
    _invertPages = value;
    _storage.setInvertPages(value);
    notifyListeners();
  }
}
