import 'package:flutter/services.dart';

/// Fichier PDF reçu d'une autre application (copié dans le cache par Android).
typedef IncomingFile = ({String path, String name});

/// Pont avec MainActivity.kt (canal "banba/open_file").
class IncomingFileService {
  static const _channel = MethodChannel('banba/open_file');

  /// PDF qui a lancé l'application, s'il y en a un (une seule fois).
  static Future<IncomingFile?> getInitialFile() async {
    try {
      return _parse(await _channel.invokeMethod<Map>('getInitialFile'));
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Appelé quand un PDF est ouvert alors que l'application tourne déjà.
  static void listen(void Function(IncomingFile file) onFile) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'fileOpened') {
        final file = _parse(call.arguments as Map?);
        if (file != null) onFile(file);
      }
    });
  }

  static IncomingFile? _parse(Map? m) {
    final path = m?['path'] as String?;
    final name = m?['name'] as String?;
    if (path == null || name == null) return null;
    return (path: path, name: name);
  }
}
