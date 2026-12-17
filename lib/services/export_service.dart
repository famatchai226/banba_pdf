import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

const _channel = MethodChannel('banba/export');

/// Dossier public où sont copiés les fichiers créés par Banba.
const exportFolderLabel = 'Téléchargements/Banba';

/// Type MIME d'après l'extension du nom de fichier.
String mimeFor(String name) => switch (p.extension(name).toLowerCase()) {
  '.pdf' => 'application/pdf',
  '.txt' => 'text/plain',
  '.md' => 'text/markdown',
  _ => 'application/octet-stream',
};

/// Copie [path] dans Téléchargements/Banba (visible dans l'appli Fichiers et
/// conservé après désinstallation). Renvoie le chemin public, ou `null` en
/// cas d'échec : la copie privée de l'appli reste utilisable.
Future<String?> exportToDownloads(String path) async {
  final name = p.basename(path);
  try {
    return await _channel.invokeMethod<String>('saveToDownloads', {
      'path': path,
      'name': name,
      'mime': mimeFor(name),
    });
  } catch (e) {
    debugPrint('Export vers Téléchargements impossible : $e');
    return null;
  }
}

/// Lance [exportToDownloads] et affiche le résultat via [messenger]
/// (à récupérer avant de quitter l'écran : le message reste visible sur
/// l'écran suivant).
Future<void> exportWithNotice(
  ScaffoldMessengerState messenger,
  String path,
) async {
  final saved = await exportToDownloads(path);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          saved != null
              ? 'Copié dans $exportFolderLabel : ${p.basename(saved)}'
              : 'Copie dans $exportFolderLabel impossible '
                    '(le fichier reste dans Banba)',
        ),
      ),
    );
}
