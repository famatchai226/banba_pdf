import 'package:material_ui/material_ui.dart';

/// Liste des marque-pages ; renvoie le numéro de page choisi.
Future<int?> showBookmarksSheet(BuildContext context, List<int> bookmarks) {
  return showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: bookmarks.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'Aucun marque-page.\nAppuyez sur l\'icône signet pour marquer la page courante.',
                textAlign: TextAlign.center,
              ),
            )
          : ListView(
              shrinkWrap: true,
              children: [
                for (final page in bookmarks)
                  ListTile(
                    leading: const Icon(Icons.bookmark),
                    title: Text('Page $page'),
                    onTap: () => Navigator.of(context).pop(page),
                  ),
              ],
            ),
    ),
  );
}
