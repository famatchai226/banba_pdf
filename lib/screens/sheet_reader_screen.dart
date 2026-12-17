import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../controllers/library_controller.dart';
import '../controllers/settings_controller.dart';
import '../documents/document_loader.dart';
import '../documents/sheet_model.dart';
import '../models/doc_entry.dart';
import '../services/share_service.dart';
import 'text_size_sheet.dart';

/// Visionneuse de tableurs (.xlsx, .xls, .csv).
///
/// La grille ([TableView]) ne construit que les cellules visibles, quelle que
/// soit la taille de la feuille. Ligne d'en-tête (A, B, C…) et colonne des
/// numéros de ligne figées.
class SheetReaderScreen extends StatefulWidget {
  const SheetReaderScreen({super.key, required this.entry});

  final DocEntry entry;

  @override
  State<SheetReaderScreen> createState() => _SheetReaderScreenState();
}

class _SheetReaderScreenState extends State<SheetReaderScreen>
    with TickerProviderStateMixin {
  static const _baseRowHeight = 34.0;
  static const _baseColumnWidth = 120.0;
  static const _labelWidth = 56.0;

  late final Future<Workbook> _future;
  Workbook? _workbook;
  TabController? _tabs;
  int _sheet = 0;

  /// Contrôleurs de défilement par feuille (gardés pour la recherche).
  final _vertical = <int, ScrollController>{};
  final _horizontal = <int, ScrollController>{};

  final _searchField = TextEditingController();
  bool _searching = false;
  bool _searchRunning = false;
  String _query = '';
  List<CellRef> _matches = const [];
  int? _matchIndex;
  Set<int> _matchKeys = const {};
  int _searchGeneration = 0;

  double _scale = 1;
  double get _rowHeight => _baseRowHeight * _scale;
  double get _columnWidth => _baseColumnWidth * _scale;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    _future = loadWorkbook(widget.entry.path, widget.entry.name);
    _future.then((wb) {
      if (!mounted) return;
      final start = widget.entry.lastSection.clamp(0, wb.sheets.length - 1);
      setState(() {
        _workbook = wb;
        _sheet = start;
        _tabs = TabController(
          length: wb.sheets.length,
          initialIndex: start,
          vsync: this,
        )..addListener(_onTabChanged);
      });
    }, onError: (_) {});
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    _tabs?.dispose();
    for (final c in [..._vertical.values, ..._horizontal.values]) {
      c.dispose();
    }
    _searchField.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ position

  ScrollController _verticalFor(int sheet) => _vertical.putIfAbsent(sheet, () {
    final row = sheet == widget.entry.lastSection
        ? math.max(0, widget.entry.lastPage - 1)
        : 0;
    final c = ScrollController(initialScrollOffset: row * _rowHeight);
    c.addListener(() => _savePosition(sheet, c));
    return c;
  });

  ScrollController _horizontalFor(int sheet) =>
      _horizontal.putIfAbsent(sheet, ScrollController.new);

  void _savePosition(int sheet, ScrollController c) {
    if (sheet != _sheet || !c.hasClients) return;
    final row = (c.offset / _rowHeight).floor();
    context.read<LibraryController>().updatePosition(
      widget.entry.path,
      row + 1,
      sheet,
    );
  }

  void _onTabChanged() {
    final i = _tabs!.index;
    if (i == _sheet) return;
    setState(() => _sheet = i);
    _updateMatchKeys();
    final c = _vertical[i];
    context.read<LibraryController>().updatePosition(
      widget.entry.path,
      c != null && c.hasClients ? (c.offset / _rowHeight).floor() + 1 : 1,
      i,
    );
  }

  // ------------------------------------------------------------ recherche

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _searchGeneration++;
        _searchField.clear();
        _query = '';
        _matches = const [];
        _matchIndex = null;
        _matchKeys = const {};
        _searchRunning = false;
      }
    });
  }

  /// Recherche par tranches, pour ne pas bloquer l'écran sur les gros classeurs.
  Future<void> _runSearch(String text) async {
    final wb = _workbook;
    final q = text.trim().toLowerCase();
    if (wb == null) return;
    final generation = ++_searchGeneration;
    setState(() {
      _query = q;
      _matches = const [];
      _matchIndex = null;
      _matchKeys = const {};
      _searchRunning = q.isNotEmpty;
    });
    if (q.isEmpty) return;

    final found = <CellRef>[];
    var work = 0;
    for (var s = 0; s < wb.sheets.length; s++) {
      final rows = wb.sheets[s].rows;
      for (var r = 0; r < rows.length; r++) {
        final row = rows[r];
        for (var c = 0; c < row.length; c++) {
          final v = row[c];
          if (v.isNotEmpty && v.toLowerCase().contains(q)) {
            found.add((sheet: s, row: r, column: c));
          }
        }
        work += row.length + 1;
        if (work > 20000) {
          work = 0;
          await Future<void>.delayed(Duration.zero);
          if (!mounted || generation != _searchGeneration) return;
        }
      }
    }
    if (!mounted || generation != _searchGeneration) return;
    // Premier résultat à partir de la feuille courante.
    var start = found.indexWhere((m) => m.sheet >= _sheet);
    if (start < 0) start = 0;
    setState(() {
      _matches = found;
      _searchRunning = false;
      _matchIndex = found.isEmpty ? null : start;
    });
    _updateMatchKeys();
    if (found.isNotEmpty) _goToMatch(start);
  }

  void _updateMatchKeys() {
    setState(() {
      _matchKeys = {
        for (final m in _matches)
          if (m.sheet == _sheet) _key(m.row, m.column),
      };
    });
  }

  static int _key(int row, int column) => row * 4096 + column;

  void _step(int delta) {
    if (_matches.isEmpty) return;
    final next = ((_matchIndex ?? 0) + delta) % _matches.length;
    setState(() => _matchIndex = next);
    _goToMatch(next);
  }

  void _goToMatch(int index) {
    final m = _matches[index];
    if (m.sheet != _sheet) {
      _tabs?.index = m.sheet; // déclenche _onTabChanged
    }
    // Attend que la grille de la feuille soit construite.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollTo(_verticalFor(m.sheet), m.row * _rowHeight);
      _scrollTo(_horizontalFor(m.sheet), m.column * _columnWidth);
    });
  }

  void _scrollTo(ScrollController c, double target) {
    if (!c.hasClients) return;
    final pos = c.position;
    final visibleStart = pos.pixels;
    final visibleEnd = pos.pixels + pos.viewportDimension * 0.6;
    if (target >= visibleStart && target <= visibleEnd) return;
    c.jumpTo(
      (target - pos.viewportDimension / 3).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      ),
    );
  }

  // ------------------------------------------------------------ cellules

  void _showCell(Sheet sheet, int row, int column) {
    final value = sheet.cell(row, column);
    if (value.isEmpty) return;
    final ref = '${columnName(column)}${row + 1}';
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Cellule $ref',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Copier',
                    icon: const Icon(Icons.copy),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: value));
                      Navigator.of(context).pop();
                    },
                  ),
                ],
              ),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.5,
                ),
                child: SingleChildScrollView(child: SelectableText(value)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ UI

  PreferredSizeWidget _appBar(SettingsController settings) {
    final wb = _workbook;
    final tabs = _tabs;
    final bottom = wb != null && tabs != null && wb.sheets.length > 1
        ? TabBar(
            controller: tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [for (final s in wb.sheets) Tab(text: s.name)],
          )
        : null;

    if (_searching) {
      final status = _searchRunning
          ? '…'
          : _matches.isEmpty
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
        bottom: bottom,
      );
    }
    return AppBar(
      title: Text(
        widget.entry.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        IconButton(
          tooltip: 'Rechercher',
          icon: const Icon(Icons.search),
          onPressed: wb == null ? null : _toggleSearch,
        ),
        PopupMenuButton<String>(
          onSelected: (v) {
            switch (v) {
              case 'size':
                showTextSizeSheet(context);
              case 'top':
                final c = _vertical[_sheet];
                if (c != null && c.hasClients) c.jumpTo(0);
                final h = _horizontal[_sheet];
                if (h != null && h.hasClients) h.jumpTo(0);
              case 'share':
                shareDocument(widget.entry);
              case 'dark':
                settings.setDarkMode(!settings.darkMode);
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'size', child: Text('Taille du texte')),
            const PopupMenuItem(value: 'top', child: Text('Revenir en A1')),
            const PopupMenuItem(value: 'share', child: Text('Partager')),
            CheckedPopupMenuItem(
              value: 'dark',
              checked: settings.darkMode,
              child: const Text('Mode nuit'),
            ),
          ],
        ),
      ],
      bottom: bottom,
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    _scale = settings.textScale;
    return Scaffold(
      appBar: _appBar(settings),
      body: FutureBuilder<Workbook>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 48,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Impossible d\'ouvrir ce tableau.\n${snap.error}',
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            );
          }
          final wb = _workbook;
          if (wb == null) {
            return const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text('Lecture du tableau…'),
                ],
              ),
            );
          }
          final sheet = wb.sheets[_sheet];
          return Column(
            children: [
              if (sheet.truncated)
                Container(
                  width: double.infinity,
                  color: Theme.of(context).colorScheme.tertiaryContainer,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: const Text(
                    'Feuille très grande : seules les 50 000 premières lignes '
                    'et 200 premières colonnes sont affichées.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              Expanded(
                child: sheet.rowCount == 0
                    ? const Center(child: Text('Cette feuille est vide'))
                    : MediaQuery(
                        data: MediaQuery.of(context)
                            .copyWith(textScaler: TextScaler.linear(_scale)),
                        child: _grid(sheet),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _grid(Sheet sheet) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final border = BorderSide(color: scheme.outlineVariant, width: 0.5);
    final headerColor = scheme.surfaceContainerHighest;
    final active = _matchIndex == null ? null : _matches[_matchIndex!];
    final textStyle = theme.textTheme.bodyMedium;
    final labelStyle = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );

    return TableView.builder(
      key: ValueKey('sheet-$_sheet'),
      verticalDetails: ScrollableDetails.vertical(
        controller: _verticalFor(_sheet),
      ),
      horizontalDetails: ScrollableDetails.horizontal(
        controller: _horizontalFor(_sheet),
      ),
      diagonalDragBehavior: DiagonalDragBehavior.free,
      pinnedRowCount: 1,
      pinnedColumnCount: 1,
      rowCount: sheet.rowCount + 1,
      columnCount: math.max(sheet.columnCount, 1) + 1,
      rowBuilder: (i) => TableSpan(
        extent: FixedTableSpanExtent(i == 0 ? 28 * _scale : _rowHeight),
        backgroundDecoration: i == 0
            ? TableSpanDecoration(color: headerColor)
            : null,
        foregroundDecoration: TableSpanDecoration(
          border: TableSpanBorder(trailing: border),
        ),
      ),
      columnBuilder: (i) => TableSpan(
        extent: FixedTableSpanExtent(i == 0 ? _labelWidth : _columnWidth),
        backgroundDecoration: i == 0
            ? TableSpanDecoration(color: headerColor)
            : null,
        foregroundDecoration: TableSpanDecoration(
          border: TableSpanBorder(trailing: border),
        ),
      ),
      cellBuilder: (context, v) {
        if (v.row == 0 || v.column == 0) {
          final label = v.row == 0 && v.column == 0
              ? ''
              : v.row == 0
              ? columnName(v.column - 1)
              : '${v.row}';
          return TableViewCell(
            child: Center(child: Text(label, style: labelStyle)),
          );
        }
        final row = v.row - 1, col = v.column - 1;
        final value = sheet.cell(row, col);
        final isActive =
            active != null &&
            active.sheet == _sheet &&
            active.row == row &&
            active.column == col;
        final isMatch =
            !isActive &&
            _matchKeys.isNotEmpty &&
            _matchKeys.contains(_key(row, col));
        final numeric = value.isNotEmpty && _looksNumeric(value);
        return TableViewCell(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _showCell(sheet, row, col),
            child: Container(
              color: isActive
                  ? Colors.orange
                  : isMatch
                  ? Colors.yellow.withValues(alpha: 0.5)
                  : null,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: numeric ? Alignment.centerRight : Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: isActive || isMatch
                    ? textStyle?.copyWith(color: Colors.black)
                    : textStyle,
              ),
            ),
          ),
        );
      },
    );
  }

  static final _numeric = RegExp(r'^[-+]?[\d\s.,]+%?$');
  static bool _looksNumeric(String v) => v.length < 30 && _numeric.hasMatch(v);
}
