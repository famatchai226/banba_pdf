import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../controllers/library_controller.dart';
import '../controllers/settings_controller.dart';
import '../models/doc_entry.dart';
import '../scanner/scan_review_screen.dart';
import '../services/incoming_file_service.dart';
import '../services/share_service.dart';
import '../services/thumbnail_service.dart';
import '../services/storage_service.dart';
import '../tools/merge_screen.dart';
import '../tools/organize_pages_screen.dart';
import 'document_reader_screen.dart';
import 'sheet_reader_screen.dart';
import 'reader_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _searchField = TextEditingController();
  bool _searching = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    IncomingFileService.listen(_openIncoming);
    IncomingFileService.getInitialFile().then((file) {
      if (file != null) _openIncoming(file);
    });
  }

  @override
  void dispose() {
    _searchField.dispose();
    super.dispose();
  }

  void _openIncoming(IncomingFile file) {
    if (!mounted) return;
    // Revient à l'accueil si un autre document était ouvert.
    Navigator.of(context).popUntil((route) => route.isFirst);
    _importAndOpen(file.path, file.name);
  }

  Future<void> _pickFile() async {
    // FileType.any : le filtre par extension d'Android ne connaît pas
    // toujours .md ; on vérifie nous-mêmes le type après le choix.
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty || files.first.path == null) return;
    await _importAndOpen(files.first.path!, files.first.name);
  }

  Future<void> _importAndOpen(String source, String name) async {
    if (docKindOf(name) == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Format non pris en charge : $name\n'
            'Formats acceptés : ${supportedExtensions.join(', ')}',
          ),
        ),
      );
      return;
    }
    // Boîte d'attente pendant la copie (gros fichiers).
    var dialogOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(),
              ),
              SizedBox(width: 20),
              Text('Ouverture…'),
            ],
          ),
        ),
      ),
    ).whenComplete(() => dialogOpen = false);
    void closeDialog() {
      if (dialogOpen && mounted) Navigator.of(context).pop();
    }

    try {
      final path = await StorageService.importFile(source, name);
      closeDialog();
      if (mounted) _openReader(path, name);
    } catch (e) {
      closeDialog();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible d\'ouvrir le fichier : $e')),
      );
    }
  }

  Future<void> _scan(ScanStart start) async {
    final scanned = await Navigator.of(context).push<ScannedPdf>(
      MaterialPageRoute(builder: (_) => ScanReviewScreen(start: start)),
    );
    if (scanned != null && mounted) _openReader(scanned.path, scanned.name);
  }

  Future<void> _merge() async {
    final path = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const MergeScreen()),
    );
    if (path != null && mounted) _openReader(path, p.basename(path));
  }

  Future<void> _organize() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    if (files.isEmpty || files.first.path == null || !mounted) return;
    final path = await StorageService.importFile(
      files.first.path!,
      files.first.name,
    );
    if (!mounted) return;
    final result = await OrganizePagesScreen.show(context, path);
    if (result == null || !mounted) return;
    if (result.overwritten) {
      ThumbnailService.instance.delete(result.path);
    }
    _openReader(result.path, p.basename(result.path));
  }

  Future<void> _openReader(String path, String name) async {
    final library = context.read<LibraryController>();
    final entry = library.open(path, name);
    final kind = entry.kind;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => kind == DocKind.pdf
            ? ReaderScreen(entry: entry)
            : spreadsheetKinds.contains(kind)
            ? SheetReaderScreen(entry: entry)
            : DocumentReaderScreen(entry: entry),
      ),
    );
    // Enregistre la position et rafraîchit la progression affichée.
    library.flush();
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _searchField.clear();
        _query = '';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    final settings = context.watch<SettingsController>();
    final items = library.search(_query);

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _searchField,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Rechercher un document…',
                  border: InputBorder.none,
                ),
                onChanged: (v) => setState(() => _query = v),
              )
            : const Text('Banba PDF'),
        leading: _searching
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: _toggleSearch,
              )
            : null,
        actions: [
          if (!_searching && library.recents.isNotEmpty)
            IconButton(
              tooltip: 'Rechercher',
              icon: const Icon(Icons.search),
              onPressed: _toggleSearch,
            ),
          PopupMenuButton<String>(
            tooltip: 'Outils',
            icon: const Icon(Icons.handyman_outlined),
            onSelected: (v) {
              switch (v) {
                case 'photos':
                  _scan(ScanStart.gallery);
                case 'merge':
                  _merge();
                case 'organize':
                  _organize();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'photos',
                child: ListTile(
                  leading: Icon(Icons.photo_library_outlined),
                  title: Text('Photos → PDF'),
                ),
              ),
              PopupMenuItem(
                value: 'merge',
                child: ListTile(
                  leading: Icon(Icons.merge_type),
                  title: Text('Fusionner des PDF'),
                ),
              ),
              PopupMenuItem(
                value: 'organize',
                child: ListTile(
                  leading: Icon(Icons.reorder),
                  title: Text('Organiser les pages'),
                ),
              ),
            ],
          ),
          IconButton(
            tooltip: settings.darkMode ? 'Mode jour' : 'Mode nuit',
            icon: Icon(settings.darkMode ? Icons.light_mode : Icons.dark_mode),
            onPressed: () => settings.setDarkMode(!settings.darkMode),
          ),
        ],
      ),
      body: library.recents.isEmpty
          ? const _EmptyState(
              icon: Icons.picture_as_pdf_outlined,
              title: 'Aucun document récent',
              subtitle: 'Appuyez sur « Ouvrir un fichier » pour commencer',
            )
          : items.isEmpty
          ? const _EmptyState(
              icon: Icons.search_off,
              title: 'Aucun résultat',
              subtitle: 'Aucun document ne correspond à cette recherche',
            )
          : GridView.builder(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 220,
                childAspectRatio: 0.62,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
              ),
              itemCount: items.length,
              itemBuilder: (context, i) => _DocumentCard(
                entry: items[i],
                onTap: () => _openReader(items[i].path, items[i].name),
              ),
            ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton.extended(
            heroTag: 'scan',
            onPressed: () => _scan(ScanStart.camera),
            icon: const Icon(Icons.document_scanner_outlined),
            label: const Text('Scanner'),
          ),
          const SizedBox(height: 12),
          FloatingActionButton.extended(
            heroTag: 'open',
            onPressed: _pickFile,
            icon: const Icon(Icons.folder_open),
            label: const Text('Ouvrir un fichier'),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.outline;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 72, color: color),
          const SizedBox(height: 12),
          Text(title, style: TextStyle(color: color)),
          const SizedBox(height: 4),
          Text(subtitle, style: TextStyle(color: color, fontSize: 12)),
        ],
      ),
    );
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({required this.entry, required this.onTap});

  final DocEntry entry;
  final VoidCallback onTap;

  void _showMenu(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                entry.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.share),
              title: const Text('Partager'),
              onTap: () {
                Navigator.of(sheet).pop();
                shareDocument(entry);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Retirer des récents'),
              onTap: () {
                Navigator.of(sheet).pop();
                context.read<LibraryController>().remove(entry.path);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final progress = entry.progress;
    final isPdf = entry.kind == DocKind.pdf;
    final pages = isPdf
        ? (entry.pageCount > 0
              ? 'Page ${entry.lastPage} / ${entry.pageCount}'
              : 'Page ${entry.lastPage}')
        : spreadsheetKinds.contains(entry.kind)
        ? 'Feuille ${entry.lastSection + 1}'
        : (progress != null ? '${(progress * 100).round()} %' : 'Non lu');
    final marks = entry.bookmarks.isEmpty
        ? ''
        : '  ·  ${entry.bookmarks.length} \u{1F516}';

    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        onLongPress: () => _showMenu(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                color: scheme.surfaceContainerHighest,
                padding: const EdgeInsets.all(8),
                child: isPdf
                    ? _PdfThumbnail(path: entry.path)
                    : _KindBadge(entry.kind ?? DocKind.text),
              ),
            ),
            if (progress != null && !spreadsheetKinds.contains(entry.kind))
              LinearProgressIndicator(value: progress, minHeight: 3),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 0, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$pages$marks',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.more_vert, size: 20),
                    onPressed: () => _showMenu(context),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Vignette des documents non-PDF : icône et extension sur fond coloré.
class _KindBadge extends StatelessWidget {
  const _KindBadge(this.kind);

  final DocKind kind;

  @override
  Widget build(BuildContext context) {
    final (icon, color, label) = switch (kind) {
      DocKind.pdf => (Icons.picture_as_pdf, Colors.red, 'PDF'),
      DocKind.text => (Icons.notes, Colors.blueGrey, 'TXT'),
      DocKind.markdown => (Icons.code, Colors.teal, 'MD'),
      DocKind.word => (Icons.description, Colors.blue, 'WORD'),
      DocKind.excel => (Icons.table_chart, Colors.green, 'EXCEL'),
      DocKind.excelLegacy => (Icons.table_chart, Colors.green, 'XLS'),
      DocKind.csv => (Icons.grid_on, Colors.lightGreen, 'CSV'),
      DocKind.powerpoint => (Icons.slideshow, Colors.deepOrange, 'POWERPOINT'),
    };
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 56, color: color),
          const SizedBox(height: 6),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.bold,
              fontSize: 12,
              letterSpacing: 1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Miniature d'un PDF, lue depuis le cache disque ([ThumbnailService]).
class _PdfThumbnail extends StatefulWidget {
  const _PdfThumbnail({required this.path});

  final String path;

  @override
  State<_PdfThumbnail> createState() => _PdfThumbnailState();
}

class _PdfThumbnailState extends State<_PdfThumbnail> {
  late Future<File?> _file;

  @override
  void initState() {
    super.initState();
    _file = ThumbnailService.instance.thumbnailFor(widget.path);
  }

  @override
  void didUpdateWidget(covariant _PdfThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _file = ThumbnailService.instance.thumbnailFor(widget.path);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: _file,
      builder: (context, snap) {
        final file = snap.data;
        if (file != null) {
          return Image.file(
            file,
            cacheWidth: ThumbnailService.width,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) =>
                const _KindBadge(DocKind.pdf),
          );
        }
        if (snap.connectionState == ConnectionState.done) {
          return const _KindBadge(DocKind.pdf);
        }
        return const SizedBox.expand();
      },
    );
  }
}
