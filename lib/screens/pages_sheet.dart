import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

/// Écran « Pages / Sommaire » : grille de miniatures et table des matières.
/// Renvoie la page (int) ou la destination (PdfDest) choisie.
class PagesSheet extends StatelessWidget {
  const PagesSheet({
    super.key,
    required this.document,
    required this.currentPage,
  });

  final PdfDocument document;
  final int currentPage;

  static Future<Object?> show(
    BuildContext context, {
    required PdfDocument document,
    required int currentPage,
  }) {
    return Navigator.of(context).push<Object>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) =>
            PagesSheet(document: document, currentPage: currentPage),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Navigation'),
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.grid_view), text: 'Pages'),
              Tab(icon: Icon(Icons.toc), text: 'Sommaire'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _PagesGrid(document: document, currentPage: currentPage),
            _Outline(document: document),
          ],
        ),
      ),
    );
  }
}

class _PagesGrid extends StatefulWidget {
  const _PagesGrid({required this.document, required this.currentPage});

  final PdfDocument document;
  final int currentPage;

  @override
  State<_PagesGrid> createState() => _PagesGridState();
}

class _PagesGridState extends State<_PagesGrid> {
  static const _crossAxisCount = 3;
  static const _aspect = 0.7;
  late final ScrollController _scroll;

  @override
  void initState() {
    super.initState();
    _scroll = ScrollController();
    // Fait défiler la grille jusqu'à la page courante.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final width = context.size?.width ?? 0;
      final cellHeight = (width / _crossAxisCount) / _aspect;
      final row = (widget.currentPage - 1) ~/ _crossAxisCount;
      _scroll.jumpTo(
        (row * cellHeight - cellHeight).clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        ),
      );
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GridView.builder(
      controller: _scroll,
      padding: const EdgeInsets.all(8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: _crossAxisCount,
        childAspectRatio: _aspect,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
      ),
      itemCount: widget.document.pages.length,
      itemBuilder: (context, i) {
        final page = i + 1;
        final current = page == widget.currentPage;
        return InkWell(
          onTap: () => Navigator.of(context).pop(page),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(
                color: current ? scheme.primary : Colors.transparent,
                width: 3,
              ),
              borderRadius: BorderRadius.circular(6),
            ),
            padding: const EdgeInsets.all(4),
            child: Column(
              children: [
                Expanded(
                  child: PdfPageView(
                    document: widget.document,
                    pageNumber: page,
                    maximumDpi: 72,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$page',
                  style: TextStyle(
                    fontWeight: current ? FontWeight.bold : null,
                    color: current ? scheme.primary : null,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Outline extends StatelessWidget {
  const _Outline({required this.document});

  final PdfDocument document;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<PdfOutlineNode>>(
      future: document.loadOutline(),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final items = <(PdfOutlineNode, int)>[];
        void walk(List<PdfOutlineNode> nodes, int level) {
          for (final n in nodes) {
            items.add((n, level));
            walk(n.children, level + 1);
          }
        }

        walk(snap.data ?? const [], 0);
        if (items.isEmpty) {
          return const Center(child: Text('Ce document n\'a pas de sommaire'));
        }
        return ListView.builder(
          itemCount: items.length,
          itemBuilder: (context, i) {
            final (node, level) = items[i];
            return ListTile(
              dense: level > 0,
              contentPadding: EdgeInsets.only(
                left: 16.0 + level * 20,
                right: 16,
              ),
              title: Text(
                node.title,
                style: TextStyle(
                  fontWeight: level == 0 ? FontWeight.w600 : null,
                ),
              ),
              trailing: node.dest == null
                  ? null
                  : Text(
                      '${node.dest!.pageNumber}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
              enabled: node.dest != null,
              onTap: () => Navigator.of(context).pop(node.dest),
            );
          },
        );
      },
    );
  }
}
