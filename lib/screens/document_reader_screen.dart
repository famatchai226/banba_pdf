import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../controllers/library_controller.dart';
import '../controllers/settings_controller.dart';
import '../documents/doc_model.dart';
import '../documents/document_loader.dart';
import '../models/doc_entry.dart';
import '../services/share_service.dart';
import 'document_view.dart';
import 'text_size_sheet.dart';

/// Lecteur des documents non-PDF : txt, md, docx, xlsx, pptx.
class DocumentReaderScreen extends StatefulWidget {
  const DocumentReaderScreen({super.key, required this.entry});

  final DocEntry entry;

  @override
  State<DocumentReaderScreen> createState() => _DocumentReaderScreenState();
}

class _DocumentReaderScreenState extends State<DocumentReaderScreen> {
  final _items = ItemScrollController();
  final _positions = ItemPositionsListener.create();
  final _searchField = TextEditingController();

  late final Future<ParsedDocument> _future;
  ParsedDocument? _doc;

  /// Bloc en haut de l'écran. Seule la barre de progression l'écoute :
  /// le défilement ne reconstruit pas la liste.
  final _currentBlock = ValueNotifier<int>(0);
  int get _current => _currentBlock.value;
  late final LibraryController _library;

  bool _searching = false;
  String _query = '';

  /// Occurrences : (index du bloc, rang de l'occurrence dans le bloc).
  List<(int, int)> _matches = const [];
  int? _matchIndex;

  DocKind get _kind => widget.entry.kind ?? DocKind.text;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    _library = context.read<LibraryController>();
    _currentBlock.value = math.max(0, widget.entry.lastPage - 1);
    _future = loadDocument(widget.entry.path, _kind).then((doc) {
      if (mounted) {
        setState(() => _doc = doc);
        context.read<LibraryController>().updatePageCount(
          widget.entry.path,
          doc.blocks.length,
        );
      }
      return doc;
    });
    _positions.itemPositions.addListener(_onScroll);
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    _positions.itemPositions.removeListener(_onScroll);
    _searchField.dispose();
    _currentBlock.dispose();
    super.dispose();
  }

  void _onScroll() {
    final visible = _positions.itemPositions.value.where(
      (p) => p.itemTrailingEdge > 0.05,
    );
    if (visible.isEmpty) return;
    final first = visible.map((p) => p.index).reduce(math.min);
    if (first == _current) return;
    _currentBlock.value = first;
    // Enregistrement différé par LibraryController ; lastPage est 1-based.
    _library.updateLastPage(widget.entry.path, first + 1);
  }

  void _jumpTo(int index, {double alignment = 0}) {
    if (!_items.isAttached) return;
    _items.jumpTo(index: index, alignment: alignment);
  }

  // ----------------------------------------------------------- recherche

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _searchField.clear();
        _query = '';
        _matches = const [];
        _matchIndex = null;
      }
    });
  }

  void _runSearch(String query) {
    final doc = _doc;
    final q = query.trim();
    if (doc == null) return;
    final matches = <(int, int)>[];
    if (q.isNotEmpty) {
      for (var i = 0; i < doc.blocks.length; i++) {
        final block = doc.blocks[i];
        final count = block is TableBlock
            // Une occurrence par cellule suffit pour naviguer dans un tableau.
            ? block.rows
                  .expand((r) => r)
                  .where((c) => findOccurrences(c, q).isNotEmpty)
                  .length
            : findOccurrences(block.plainText, q).length;
        for (var k = 0; k < count; k++) {
          matches.add((i, k));
        }
      }
    }
    // Première occurrence après la position actuelle.
    int? start;
    if (matches.isNotEmpty) {
      start = matches.indexWhere((m) => m.$1 >= _current);
      if (start < 0) start = 0;
    }
    setState(() {
      _query = q;
      _matches = matches;
      _matchIndex = start;
    });
    if (start != null) _jumpTo(matches[start].$1, alignment: 0.3);
  }

  void _step(int delta) {
    if (_matches.isEmpty) return;
    final next = ((_matchIndex ?? 0) + delta) % _matches.length;
    setState(() => _matchIndex = next);
    _jumpTo(_matches[next].$1, alignment: 0.3);
  }

  // ------------------------------------------------------------ actions

  Future<void> _showSections() async {
    final doc = _doc;
    if (doc == null) return;
    final currentSection = doc.sections.lastWhere(
      (s) => s <= _current,
      orElse: () => -1,
    );
    final target = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final i in doc.sections)
              ListTile(
                leading: Icon(Icons.slideshow_outlined),
                title: Text((doc.blocks[i] as SectionBlock).title),
                selected: i == currentSection,
                onTap: () => Navigator.of(context).pop(i),
              ),
          ],
        ),
      ),
    );
    if (target != null) _jumpTo(target);
  }

  // ---------------------------------------------------------------- UI

  PreferredSizeWidget _appBar(SettingsController settings) {
    if (_searching) {
      final status = _matches.isEmpty
          ? (_query.isEmpty ? '' : '0')
          : '${(_matchIndex ?? 0) + 1}/${_matches.length}';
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
          onSubmitted: _runSearch,
        ),
        actions: [
          Center(child: Text(status)),
          IconButton(
            tooltip: 'Précédent',
            icon: const Icon(Icons.keyboard_arrow_up),
            onPressed: _matches.isEmpty ? null : () => _step(-1),
          ),
          IconButton(
            tooltip: 'Suivant',
            icon: const Icon(Icons.keyboard_arrow_down),
            onPressed: _matches.isEmpty ? null : () => _step(1),
          ),
        ],
      );
    }
    final hasSections = (_doc?.sections.length ?? 0) > 1;
    return AppBar(
      title: Text(
        widget.entry.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        if (hasSections)
          IconButton(
            tooltip: 'Diapositives',
            icon: const Icon(Icons.list_alt),
            onPressed: _showSections,
          ),
        IconButton(
          tooltip: 'Rechercher',
          icon: const Icon(Icons.search),
          onPressed: _doc == null ? null : _toggleSearch,
        ),
        PopupMenuButton<String>(
          onSelected: (v) {
            switch (v) {
              case 'size':
                showTextSizeSheet(context);
              case 'top':
                _jumpTo(0);
              case 'share':
                shareDocument(widget.entry);
              case 'dark':
                settings.setDarkMode(!settings.darkMode);
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'size', child: Text('Taille du texte')),
            const PopupMenuItem(value: 'top', child: Text('Revenir au début')),
            const PopupMenuItem(value: 'share', child: Text('Partager')),
            CheckedPopupMenuItem(
              value: 'dark',
              checked: settings.darkMode,
              child: const Text('Mode nuit'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    return Scaffold(
      appBar: _appBar(settings),
      body: FutureBuilder<ParsedDocument>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Impossible de lire ce document.\n${snap.error}',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          final doc = snap.data;
          if (doc == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (doc.blocks.isEmpty) {
            return const Center(child: Text('Ce document est vide'));
          }
          return MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(settings.textScale)),
            child: _list(doc),
          );
        },
      ),
      bottomNavigationBar: _progressBar(),
    );
  }

  Widget _list(ParsedDocument doc) {
    final highlight = _query.isEmpty
        ? null
        : SearchHighlight(
            _query,
            activeBlock: _matchIndex == null ? null : _matches[_matchIndex!].$1,
            activeOccurrence: _matchIndex == null
                ? null
                : _matches[_matchIndex!].$2,
          );
    final initial = (widget.entry.lastPage - 1).clamp(0, doc.blocks.length - 1);
    final list = ScrollablePositionedList.builder(
      itemScrollController: _items,
      itemPositionsListener: _positions,
      initialScrollIndex: initial,
      padding: const EdgeInsets.only(top: 8, bottom: 48),
      itemCount: doc.blocks.length,
      itemBuilder: (context, i) =>
          DocBlockView(block: doc.blocks[i], index: i, highlight: highlight),
    );

    return Scrollbar(child: list);
  }

  Widget? _progressBar() {
    final doc = _doc;
    if (doc == null || doc.blocks.length < 2) return null;
    return ValueListenableBuilder<int>(
      valueListenable: _currentBlock,
      builder: (context, _, _) => _progressContent(doc),
    );
  }

  Widget _progressContent(ParsedDocument doc) {
    final progress = (_current + 1) / doc.blocks.length;
    final section = doc.sections.lastWhere(
      (s) => s <= _current,
      orElse: () => -1,
    );
    final label = section >= 0
        ? (doc.blocks[section] as SectionBlock).title
        : '${(progress * 100).round()} %';
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LinearProgressIndicator(value: progress, minHeight: 2),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}
