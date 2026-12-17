import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/doc_entry.dart';
import 'doc_model.dart';
import 'office_parsers.dart';
import 'sheet_model.dart';
import 'sheet_parsers.dart';
import 'text_parsers.dart';

/// Lit et convertit un tableur (.xlsx, .xls, .csv) dans un isolat séparé.
Future<Workbook> loadWorkbook(String path, String fileName) =>
    compute(_loadWorkbook, (path, fileName));

Workbook _loadWorkbook((String, String) args) {
  final (path, fileName) = args;
  return parseSpreadsheet(File(path).readAsBytesSync(), fileName: fileName);
}

/// Lit et convertit un document non-PDF dans un isolat séparé.
Future<ParsedDocument> loadDocument(String path, DocKind kind) =>
    compute(_load, (path, kind));

ParsedDocument _load((String, DocKind) args) {
  final (path, kind) = args;
  final bytes = File(path).readAsBytesSync();
  return parseDocumentBytes(bytes, kind);
}

ParsedDocument parseDocumentBytes(Uint8List bytes, DocKind kind) {
  return switch (kind) {
    DocKind.text => parsePlainText(decodeText(bytes)),
    DocKind.markdown => parseMarkdown(decodeText(bytes)),
    DocKind.word => parseDocx(bytes),
    DocKind.powerpoint => parsePptx(bytes),
    DocKind.pdf ||
    DocKind.excel ||
    DocKind.excelLegacy ||
    DocKind.csv => throw ArgumentError('$kind : utiliser un autre lecteur'),
  };
}

/// UTF-8 (avec ou sans BOM), UTF-16 avec BOM, sinon Latin-1 (Windows-1252 simplifié).
String decodeText(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  if (bytes.length >= 2) {
    final le = bytes[0] == 0xFF && bytes[1] == 0xFE;
    final be = bytes[0] == 0xFE && bytes[1] == 0xFF;
    if (le || be) {
      final units = <int>[];
      for (var i = 2; i + 1 < bytes.length; i += 2) {
        units.add(
          le ? bytes[i] | (bytes[i + 1] << 8) : (bytes[i] << 8) | bytes[i + 1],
        );
      }
      return String.fromCharCodes(units);
    }
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}
