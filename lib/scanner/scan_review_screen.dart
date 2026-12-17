import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../services/export_service.dart';
import '../tools/pdf_tools.dart';
import 'camera_screen.dart';
import 'crop_screen.dart';
import 'image_processing.dart';
import 'scan_session.dart';

/// Comment commencer : par la caméra ou par la galerie.
enum ScanStart { camera, gallery }

/// Résultat d'un scan enregistré.
class ScannedPdf {
  const ScannedPdf(this.path, this.name);
  final String path;
  final String name;
}

/// Révision des pages scannées (ordre, recadrage, rotation, filtre) puis
/// enregistrement en PDF. Renvoie un [ScannedPdf] ou `null`.
class ScanReviewScreen extends StatefulWidget {
  const ScanReviewScreen({super.key, required this.start});

  final ScanStart start;

  @override
  State<ScanReviewScreen> createState() => _ScanReviewScreenState();
}

class _ScanReviewScreenState extends State<ScanReviewScreen> {
  ScanSession? _session;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    ScanSession.create().then((session) {
      if (!mounted) {
        session.dispose();
        return;
      }
      setState(() => _session = session);
      session.addListener(_onSession);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (widget.start == ScanStart.camera) {
          await _openCamera();
        } else {
          await _pickImages();
        }
        // Rien de capturé : on quitte directement.
        if (mounted && session.pages.isEmpty && session.pending == 0) {
          Navigator.of(context).pop();
        }
      });
    });
  }

  @override
  void dispose() {
    _session?.removeListener(_onSession);
    _session?.dispose();
    super.dispose();
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  Future<void> _openCamera() => Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => CameraScreen(session: _session!)),
  );

  Future<void> _pickImages() async {
    final files = await FilePicker.pickFiles(
      type: FileType.image,
    );
    for (final f in files) {
      if (f.path == null) continue;
      final bytes = await File(f.path!).readAsBytes();
      _session!.addPhoto(bytes).then(
        (_) {},
        onError: (Object e) => _snack('Image illisible : ${f.name}'),
      );
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _crop(ScanPage page) async {
    final corners = await CropScreen.show(
      context,
      sourcePath: page.sourcePath,
      corners: page.corners,
    );
    if (corners == null) return;
    page.corners = corners;
    await _session!.process(page);
  }

  Future<void> _rotate(ScanPage page) async {
    page.quarterTurns = (page.quarterTurns + 1) % 4;
    await _session!.process(page);
  }

  Future<void> _setFilter(ScanPage page, ScanFilter filter) async {
    page.filter = filter;
    await _session!.process(page);
  }

  Future<void> _filterAll(ScanFilter filter) async {
    for (final page in [..._session!.pages]) {
      if (page.filter == filter) continue;
      page.filter = filter;
      await _session!.process(page);
    }
  }

  Future<bool> _confirmDiscard() async {
    final session = _session;
    if (session == null || session.pages.isEmpty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Abandonner le scan ?'),
        content: const Text('Les pages scannées seront perdues.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Continuer'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Abandonner'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _save() async {
    final session = _session!;
    if (session.isBusy) {
      _snack('Patientez, des pages sont en cours de traitement…');
      return;
    }
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final field = TextEditingController(
      text:
          'Scan ${now.year}-${two(now.month)}-${two(now.day)} '
          '${two(now.hour)}h${two(now.minute)}',
    );
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enregistrer en PDF'),
        content: TextField(
          controller: field,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Nom du fichier'),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(field.text),
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
    field.dispose();
    if (name == null) return;
    setState(() => _saving = true);
    try {
      final path = await newLibraryPath(name);
      await buildPdfFromJpegs(session.processedPaths, path);
      if (!mounted) return;
      exportWithNotice(ScaffoldMessenger.of(context), path);
      Navigator.of(context).pop(
        ScannedPdf(path, path.split(Platform.pathSeparator).last),
      );
    } catch (e) {
      _snack('Échec de l\'enregistrement : $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final pages = session?.pages ?? const <ScanPage>[];
    final pending = session?.pending ?? 0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            '${pages.length} page${pages.length > 1 ? 's' : ''}'
            '${pending > 0 ? ' (+$pending…)' : ''}',
          ),
          actions: [
            PopupMenuButton<ScanFilter>(
              tooltip: 'Filtre pour toutes les pages',
              icon: const Icon(Icons.auto_awesome),
              onSelected: _filterAll,
              itemBuilder: (_) => [
                for (final f in ScanFilter.values)
                  PopupMenuItem(
                    value: f,
                    child: Text('Toutes : ${scanFilterLabels[f]}'),
                  ),
              ],
            ),
            IconButton(
              tooltip: 'Enregistrer en PDF',
              icon: const Icon(Icons.save_alt),
              onPressed: pages.isEmpty || _saving ? null : _save,
            ),
          ],
        ),
        body: session == null || _saving
            ? const Center(child: CircularProgressIndicator())
            : ReorderableListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                itemCount: pages.length,
                onReorderItem: session.reorder,
                itemBuilder: (context, i) => _PageCard(
                  key: ValueKey(pages[i].id),
                  index: i,
                  page: pages[i],
                  onCrop: () => _crop(pages[i]),
                  onRotate: () => _rotate(pages[i]),
                  onFilter: (f) => _setFilter(pages[i], f),
                  onDelete: () => session.remove(pages[i]),
                ),
              ),
        floatingActionButton: session == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FloatingActionButton.small(
                    heroTag: 'gallery',
                    tooltip: 'Ajouter depuis la galerie',
                    onPressed: _pickImages,
                    child: const Icon(Icons.photo_library_outlined),
                  ),
                  const SizedBox(width: 12),
                  FloatingActionButton.extended(
                    heroTag: 'camera',
                    onPressed: _openCamera,
                    icon: const Icon(Icons.add_a_photo_outlined),
                    label: const Text('Ajouter'),
                  ),
                ],
              ),
      ),
    );
  }
}

class _PageCard extends StatelessWidget {
  const _PageCard({
    super.key,
    required this.index,
    required this.page,
    required this.onCrop,
    required this.onRotate,
    required this.onFilter,
    required this.onDelete,
  });

  final int index;
  final ScanPage page;
  final VoidCallback onCrop;
  final VoidCallback onRotate;
  final ValueChanged<ScanFilter> onFilter;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final processed = page.processedPath;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          SizedBox(
            height: 320,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (processed != null)
                  Image.file(
                    File(processed),
                    fit: BoxFit.contain,
                    cacheWidth: 700,
                    gaplessPlayback: true,
                  ),
                if (page.busy || processed == null)
                  const Center(child: CircularProgressIndicator()),
                Positioned(
                  left: 8,
                  top: 8,
                  child: CircleAvatar(radius: 14, child: Text('${index + 1}')),
                ),
              ],
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                tooltip: 'Recadrer',
                icon: const Icon(Icons.crop),
                onPressed: page.busy ? null : onCrop,
              ),
              IconButton(
                tooltip: 'Tourner',
                icon: const Icon(Icons.rotate_right),
                onPressed: page.busy ? null : onRotate,
              ),
              PopupMenuButton<ScanFilter>(
                tooltip: 'Filtre',
                enabled: !page.busy,
                onSelected: onFilter,
                itemBuilder: (_) => [
                  for (final f in ScanFilter.values)
                    CheckedPopupMenuItem(
                      value: f,
                      checked: page.filter == f,
                      child: Text(scanFilterLabels[f]!),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.filter_b_and_w),
                      const SizedBox(width: 4),
                      Text(scanFilterLabels[page.filter]!),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Supprimer la page',
                icon: const Icon(Icons.delete_outline),
                onPressed: onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
