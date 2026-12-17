import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../controllers/library_controller.dart';
import '../controllers/settings_controller.dart';
import '../models/doc_entry.dart';
import '../services/share_service.dart';
import '../services/thumbnail_service.dart';
import '../tools/ocr_result_screen.dart';
import '../tools/organize_pages_screen.dart';
import 'bookmarks_sheet.dart';
import 'pages_sheet.dart';

const _invertFilter = ColorFilter.matrix(<double>[
  -1, 0, 0, 0, 255, //
  0, -1, 0, 0, 255, //
  0, 0, -1, 0, 255, //
  0, 0, 0, 1, 0, //
]);

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key, required this.entry});

  final DocEntry entry;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  final _controller = PdfViewerController();
  late final PdfTextSearcher _searcher = PdfTextSearcher(_controller)
    ..addListener(_onSearchUpdate);
  final _searchField = TextEditingController();

  bool _searching = false;
  bool _fullscreen = false;
  PdfDocument? _document;
  int _page = 1;
  int _pageCount = 0;

  /// Augmente quand le fichier est réécrit, pour forcer le rechargement
  /// (pdfrx garde les documents en cache par clé).
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _page = widget.entry.lastPage;
    WakelockPlus.enable();
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _searcher
      ..removeListener(_onSearchUpdate)
      ..dispose();
    _searchField.dispose();
    super.dispose();
  }

  void _onSearchUpdate() {
    if (mounted) setState(() {});
  }

  void _onPageChanged(int? page) {
    if (page == null) return;
    setState(() => _page = page);
    context.read<LibraryController>().updateLastPage(widget.entry.path, page);
  }

  void _toggleFullscreen() {
    setState(() => _fullscreen = !_fullscreen);
    SystemChrome.setEnabledSystemUIMode(
      _fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  Future<void> _showPages() async {
    final doc = _document;
    if (doc == null) return;
    final target = await PagesSheet.show(
      context,
      document: doc,
      currentPage: _page,
    );
    if (!_controller.isReady) return;
    if (target is int) {
      await _controller.goToPage(pageNumber: target);
    } else if (target is PdfDest) {
      await _controller.goToDest(target);
    }
  }

  void _toggleSearch() {
    setState(() => _searching = !_searching);
    if (!_searching) {
      _searchField.clear();
      _searcher.resetTextSearch();
    }
  }

  void _toggleBookmark() {
    final added = context.read<LibraryController>().toggleBookmark(
      widget.entry.path,
      _page,
    );
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            added
                ? 'Page $_page ajoutée aux marque-pages'
                : 'Marque-page de la page $_page retiré',
          ),
          duration: const Duration(seconds: 1),
        ),
      );
  }

  Future<void> _showBookmarks() async {
    final page = await showBookmarksSheet(context, widget.entry.bookmarks);
    if (page != null && _controller.isReady) {
      await _controller.goToPage(pageNumber: page);
    }
  }

  Future<void> _askPage() async {
    if (_pageCount == 0) return;
    final field = TextEditingController();
    final page = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Aller à la page'),
        content: TextField(
          controller: field,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(hintText: '1 – $_pageCount'),
          onSubmitted: (v) => Navigator.of(context).pop(int.tryParse(v)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(int.tryParse(field.text)),
            child: const Text('Aller'),
          ),
        ],
      ),
    );
    field.dispose();
    if (page != null && page >= 1 && page <= _pageCount) {
      await _controller.goToPage(pageNumber: page);
    }
  }

  Future<void> _organize() async {
    final result = await OrganizePagesScreen.show(context, widget.entry.path);
    if (result == null || !mounted) return;
    if (!result.overwritten) {
      final library = context.read<LibraryController>();
      final entry = library.open(result.path, p.basename(result.path));
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => ReaderScreen(entry: entry)),
      );
      return;
    }
    ThumbnailService.instance.delete(widget.entry.path);
    _searchField.clear();
    _searcher.resetTextSearch();
    setState(() {
      _searching = false;
      _document = null;
      _page = 1;
      _revision++;
    });
  }

  Future<void> _ocr() async {
    final all = await showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Reconnaître le texte'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('Page actuelle ($_page)'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('Tout le document ($_pageCount pages)'),
          ),
        ],
      ),
    );
    if (all == null || !mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => OcrResultScreen(
          pdfPath: widget.entry.path,
          pdfName: widget.entry.name,
          pageNumbers: all
              ? [for (var i = 1; i <= _pageCount; i++) i]
              : [_page],
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(SettingsController settings) {
    if (_searching) {
      final total = _searcher.matches.length;
      final current = _searcher.currentIndex;
      final status = _searcher.isSearching
          ? '…'
          : total == 0
          ? '0'
          : '${(current ?? 0) + 1}/$total';
      return AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: _toggleSearch,
        ),
        title: TextField(
          controller: _searchField,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: 'Rechercher…',
            border: InputBorder.none,
          ),
          onSubmitted: (text) {
            if (text.trim().isEmpty) return;
            _searcher.startTextSearch(text.trim());
          },
        ),
        actions: [
          Center(child: Text(status)),
          IconButton(
            tooltip: 'Précédent',
            icon: const Icon(Icons.keyboard_arrow_up),
            onPressed: total > 0 ? _searcher.goToPrevMatch : null,
          ),
          IconButton(
            tooltip: 'Suivant',
            icon: const Icon(Icons.keyboard_arrow_down),
            onPressed: total > 0 ? _searcher.goToNextMatch : null,
          ),
        ],
      );
    }

    final bookmarked =
        context
            .watch<LibraryController>()
            .find(widget.entry.path)
            ?.bookmarks
            .contains(_page) ??
        false;
    return AppBar(
      title: Text(
        widget.entry.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        IconButton(
          tooltip: 'Pages et sommaire',
          icon: const Icon(Icons.grid_view),
          onPressed: _showPages,
        ),
        IconButton(
          tooltip: 'Rechercher',
          icon: const Icon(Icons.search),
          onPressed: _toggleSearch,
        ),
        IconButton(
          tooltip: 'Marquer cette page',
          icon: Icon(bookmarked ? Icons.bookmark : Icons.bookmark_border),
          onPressed: _toggleBookmark,
        ),
        PopupMenuButton<String>(
          onSelected: (v) {
            switch (v) {
              case 'share':
                shareDocument(widget.entry);
              case 'fullscreen':
                _toggleFullscreen();
              case 'bookmarks':
                _showBookmarks();
              case 'goto':
                _askPage();
              case 'organize':
                _organize();
              case 'ocr':
                _ocr();
              case 'dark':
                settings.setDarkMode(!settings.darkMode);
              case 'invert':
                settings.setInvertPages(!settings.invertPages);
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(
              value: 'bookmarks',
              child: Text('Marque-pages'),
            ),
            const PopupMenuItem(value: 'goto', child: Text('Aller à la page…')),
            const PopupMenuItem(value: 'share', child: Text('Partager')),
            const PopupMenuItem(
              value: 'organize',
              child: Text('Organiser les pages'),
            ),
            PopupMenuItem(
              value: 'ocr',
              enabled: _pageCount > 0,
              child: const Text('Reconnaître le texte (OCR)'),
            ),
            const PopupMenuItem(
              value: 'fullscreen',
              child: Text('Plein écran'),
            ),
            CheckedPopupMenuItem(
              value: 'dark',
              checked: settings.darkMode,
              child: const Text('Mode nuit'),
            ),
            CheckedPopupMenuItem(
              value: 'invert',
              checked: settings.invertPages,
              child: const Text('Inverser les couleurs des pages'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: _fullscreen ? null : _buildAppBar(settings),
      body: Stack(
        children: [
          PdfViewer(
            PdfDocumentRefFile(
              widget.entry.path,
              key: PdfDocumentRefKey(widget.entry.path, [_revision]),
            ),
            key: ValueKey(_revision),
            controller: _controller,
            initialPageNumber: _revision == 0 ? widget.entry.lastPage : 1,
            params: PdfViewerParams(
              backgroundColor: scheme.surfaceContainerHighest,
              pageImageColorFilter: settings.invertPages ? _invertFilter : null,
              pagePaintCallbacks: [_searcher.pageTextMatchPaintCallback],
              onViewerReady: (document, controller) {
                setState(() {
                  _document = document;
                  _pageCount = document.pages.length;
                });
                context.read<LibraryController>().updatePageCount(
                  widget.entry.path,
                  _pageCount,
                );
              },
              onGeneralTap: (context, controller, details) {
                if (details.type != PdfViewerGeneralTapType.tap || _searching) {
                  return false;
                }
                _toggleFullscreen();
                return true;
              },
              onPageChanged: _onPageChanged,
              errorBannerBuilder: (context, error, stackTrace, documentRef) =>
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Impossible de lire ce PDF.\n$error',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
            ),
          ),
          if (_pageCount > 0 && !_fullscreen)
            Positioned(
              bottom: 16,
              left: 0,
              right: 0,
              child: Center(
                child: GestureDetector(
                  onTap: _askPage,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.inverseSurface.withValues(alpha: 0.8),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      '$_page / $_pageCount',
                      style: TextStyle(color: scheme.onInverseSurface),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
