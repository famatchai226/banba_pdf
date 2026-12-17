import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

/// Outils communs aux formats Office Open XML (archives ZIP de XML).

class OoxmlZip {
  OoxmlZip(Uint8List bytes) : _archive = ZipDecoder().decodeBytes(bytes);

  final Archive _archive;

  /// Contenu texte d'une partie, ou null si elle n'existe pas.
  String? text(String path) {
    final f = _archive.findFile(path);
    if (f == null) return null;
    return utf8.decode(f.content, allowMalformed: true);
  }

  XmlDocument? xml(String path) {
    final f = _archive.findFile(path);
    if (f == null) return null;
    return XmlDocument.parse(utf8.decode(f.content, allowMalformed: true));
  }

  /// Relations d'une partie : Id → chemin résolu dans l'archive.
  Map<String, String> rels(String partPath) {
    final dir = p.posix.dirname(partPath);
    final relsPath = p.posix.join(
      dir,
      '_rels',
      '${p.posix.basename(partPath)}.rels',
    );
    final doc = xml(relsPath);
    if (doc == null) return {};
    return {
      for (final r in doc.rootElement.childElements)
        if (xmlAttr(r, 'Id') != null && xmlAttr(r, 'Target') != null)
          xmlAttr(r, 'Id')!: _resolve(dir, xmlAttr(r, 'Target')!),
    };
  }

  static String _resolve(String dir, String target) => target.startsWith('/')
      ? target.substring(1)
      : p.posix.normalize(p.posix.join(dir, target));
}

String? xmlAttr(XmlElement e, String local) {
  for (final a in e.attributes) {
    if (a.name.local == local) return a.value;
  }
  return null;
}

/// Identifiant de relation (r:id), distinct d'un éventuel attribut « id » sans préfixe.
String? xmlRelId(XmlElement e) {
  for (final a in e.attributes) {
    if (a.name.local == 'id' && a.name.prefix != null) return a.value;
  }
  return null;
}
