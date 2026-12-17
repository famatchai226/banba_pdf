import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../services/export_service.dart';
import 'pdf_tools.dart';

/// Résultat de l'organisation : chemin du PDF écrit et s'il remplace
/// l'original.
class OrganizeResult {
  const OrganizeResult(this.path, {required this.overwritten});
  final String path;
  final bool overwritten;
}

/// Réordonner, tourner et supprimer les pages d'un PDF.
class OrganizePagesScreen extends StatefulWidget {
  const OrganizePagesScreen({super.key, required this.path});

  final String path;

  static Future<OrganizeResult?> show(BuildContext context, String path) =>
      Navigator.of(context).push<OrganizeResult>(
        MaterialPageRoute(builder: (_) => OrganizePagesScreen(path: path)),
      );

  @override
  State<OrganizePagesScreen> createState() => _OrganizePagesScreenState();
}

class _OrganizePagesScreenState extends State<OrganizePagesScreen> {
  PdfDocument? _doc;
  Object? _error;
  List<PageEdit> _edits = [];
  final Set<int> _selected = {}; // index d'origine des pages cochées
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    PdfDocument.openFile(widget.path).then(
      (doc) {
        if (!mounted) {
          doc.dispose();
          return;
        }
        setState(() {
          _doc = doc;
          _edits = identityEdits(doc.pages.length);
        });
      },
      onError: (Object e) {
        if (mounted) setState(() => _error = e);
      },
    );
  }

  @override
  void dispose() {
    _doc?.dispose();
    super.dispose();
  }

  bool get _changed => _doc != null && !isIdentity(_edits, _doc!.pages.length);

  void _rotateSelectedOr(PageEdit? single) {
    setState(() {
      _edits = [
        for (final e in _edits)
          (single == null ? _selected.contains(e.source) : e == single)
              ? e.rotated()
              : e,
      ];
    });
  }

  void _deleteSelected() {
    if (_selected.length >= _edits.length) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Le PDF doit garder au moins une page')),
      );
      return;
    }
    setState(() {
      _edits = [
        for (final e in _edits)
          if (!_selected.contains(e.source)) e,
      ];
      _selected.clear();
    });
  }

  Future<void> _save({required bool overwrite}) async {
    setState(() => _saving = true);
    try {
      final out = overwrite
          ? widget.path
          : await newLibraryPath(
              '${p.basenameWithoutExtension(widget.path)} (modifié)',
            );
      // Libère notre lecture du fichier avant de le réécrire.
      final doc = _doc;
      _doc = null;
      await doc?.dispose();
      await rebuildPdf(widget.path, _edits, out);
      if (!mounted) return;
      // Une copie est un nouveau fichier : on l'exporte aussi.
      if (!overwrite) exportWithNotice(ScaffoldMessenger.of(context), out);
      Navigator.of(context).pop(OrganizeResult(out, overwritten: overwrite));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Échec de l\'enregistrement : $e')),
      );
      // Rouvre le document pour continuer.
      final doc = await PdfDocument.openFile(widget.path);
      if (mounted) {
        setState(() => _doc = doc);
      } else {
        doc.dispose();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    final selecting = _selected.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          selecting
              ? '${_selected.length} sélectionnée(s)'
              : 'Organiser les pages',
        ),
        actions: [
          if (selecting) ...[
            IconButton(
              tooltip: 'Tourner la sélection',
              icon: const Icon(Icons.rotate_right),
              onPressed: () => _rotateSelectedOr(null),
            ),
            IconButton(
              tooltip: 'Supprimer la sélection',
              icon: const Icon(Icons.delete_outline),
              onPressed: _deleteSelected,
            ),
          ],
          PopupMenuButton<bool>(
            tooltip: 'Enregistrer',
            icon: const Icon(Icons.save_alt),
            enabled: _changed && !_saving,
            onSelected: (overwrite) => _save(overwrite: overwrite),
            itemBuilder: (_) => const [
              PopupMenuItem(value: true, child: Text('Enregistrer')),
              PopupMenuItem(
                value: false,
                child: Text('Enregistrer une copie'),
              ),
            ],
          ),
        ],
      ),
      body: _error != null
          ? Center(child: Text('Impossible d\'ouvrir ce PDF.\n$_error'))
          : doc == null || _saving
          ? const Center(child: CircularProgressIndicator())
          : ReorderableListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: _edits.length,
              onReorderItem: (from, to) =>
                  setState(() => _edits = moveItem(_edits, from, to)),
              itemBuilder: (context, i) {
                final e = _edits[i];
                return ListTile(
                  key: ValueKey(e.source),
                  contentPadding: const EdgeInsets.fromLTRB(8, 4, 48, 4),
                  leading: Checkbox(
                    value: _selected.contains(e.source),
                    onChanged: (v) => setState(() {
                      if (v ?? false) {
                        _selected.add(e.source);
                      } else {
                        _selected.remove(e.source);
                      }
                    }),
                  ),
                  title: SizedBox(
                    height: 120,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 100,
                          child: RotatedBox(
                            quarterTurns: e.quarterTurns,
                            child: PdfPageView(
                              document: doc,
                              pageNumber: e.source + 1,
                              maximumDpi: 72,
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Text('Page ${i + 1}'),
                        if (e.source != i)
                          Text(
                            '  (était ${e.source + 1})',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Tourner',
                    icon: const Icon(Icons.rotate_right),
                    onPressed: () => _rotateSelectedOr(e),
                  ),
                );
              },
            ),
    );
  }
}
