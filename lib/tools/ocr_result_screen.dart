import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../controllers/library_controller.dart';
import '../screens/document_reader_screen.dart';
import '../services/export_service.dart';
import 'ocr_service.dart';
import 'pdf_tools.dart';

/// Lance la reconnaissance de texte sur des pages d'un PDF et affiche le
/// résultat (copier, partager, enregistrer en .txt).
class OcrResultScreen extends StatefulWidget {
  const OcrResultScreen({
    super.key,
    required this.pdfPath,
    required this.pdfName,
    required this.pageNumbers,
  });

  final String pdfPath;
  final String pdfName;
  final List<int> pageNumbers;

  @override
  State<OcrResultScreen> createState() => _OcrResultScreenState();
}

class _OcrResultScreenState extends State<OcrResultScreen> {
  OcrResult? _result;
  Object? _error;
  int _done = 0;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _run() async {
    try {
      final result = await ocrPdf(
        widget.pdfPath,
        widget.pageNumbers,
        onProgress: (done, _) {
          if (mounted) setState(() => _done = done);
        },
        isCancelled: () => _cancelled,
      );
      if (mounted) setState(() => _result = result);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) _snack('Texte copié');
  }

  Future<void> _saveTxt(String text) async {
    final base = '${p.basenameWithoutExtension(widget.pdfName)} (texte)';
    final path = await newLibraryPath(base, ext: 'txt');
    await File(path).writeAsString(text);
    if (!mounted) return;
    exportWithNotice(ScaffoldMessenger.of(context), path);
    final entry = context.read<LibraryController>().open(
      path,
      p.basename(path),
    );
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => DocumentReaderScreen(entry: entry),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final total = widget.pageNumbers.length;
    final text = result?.fullText ?? '';
    final empty = result != null && text.replaceAll(RegExp(r'[\s—]|Page \d+'), '').isEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Texte reconnu'),
        actions: [
          if (result != null && !empty) ...[
            IconButton(
              tooltip: 'Copier',
              icon: const Icon(Icons.copy),
              onPressed: () => _copy(text),
            ),
            IconButton(
              tooltip: 'Partager',
              icon: const Icon(Icons.share),
              onPressed: () => SharePlus.instance.share(ShareParams(text: text)),
            ),
            IconButton(
              tooltip: 'Enregistrer en .txt',
              icon: const Icon(Icons.save_alt),
              onPressed: () => _saveTxt(text),
            ),
          ],
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'La reconnaissance a échoué.\n$_error',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : result == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LinearProgressIndicator(
                      value: total == 0 ? null : _done / total,
                    ),
                    const SizedBox(height: 16),
                    Text('Reconnaissance du texte… page $_done / $total'),
                    const SizedBox(height: 16),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Annuler'),
                    ),
                  ],
                ),
              ),
            )
          : empty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Aucun texte trouvé.\n'
                  'Essayez un scan plus net, avec le filtre « N&B ».',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SelectableText(
                text,
                key: const Key('ocr_text'),
                style: const TextStyle(fontSize: 16, height: 1.4),
              ),
            ),
    );
  }
}
