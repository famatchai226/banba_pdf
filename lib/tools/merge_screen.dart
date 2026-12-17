import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../services/export_service.dart';
import 'pdf_tools.dart';

/// Choisir plusieurs PDF, les ordonner et les fusionner.
/// Renvoie le chemin du PDF créé, ou `null`.
class MergeScreen extends StatefulWidget {
  const MergeScreen({super.key});

  @override
  State<MergeScreen> createState() => _MergeScreenState();
}

class _MergeScreenState extends State<MergeScreen> {
  final List<PlatformFile> _files = [];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _add());
  }

  Future<void> _add() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    setState(() => _files.addAll(files.where((f) => f.path != null)));
  }

  Future<void> _merge() async {
    setState(() => _saving = true);
    try {
      final first = p.basenameWithoutExtension(_files.first.name);
      final out = await newLibraryPath('$first (fusion)');
      await mergePdfs([for (final f in _files) f.path!], out);
      if (!mounted) return;
      exportWithNotice(ScaffoldMessenger.of(context), out);
      Navigator.of(context).pop(out);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Échec de la fusion : $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Fusionner des PDF'),
        actions: [
          TextButton(
            onPressed: _files.length >= 2 && !_saving ? _merge : null,
            child: const Text('Fusionner'),
          ),
        ],
      ),
      body: _saving
          ? const Center(child: CircularProgressIndicator())
          : _files.isEmpty
          ? const Center(child: Text('Ajoutez au moins deux PDF'))
          : ReorderableListView.builder(
              itemCount: _files.length,
              onReorderItem: (from, to) => setState(() {
                final moved = moveItem(_files, from, to);
                _files
                  ..clear()
                  ..addAll(moved);
              }),
              itemBuilder: (context, i) => ListTile(
                key: ObjectKey(_files[i]),
                leading: CircleAvatar(child: Text('${i + 1}')),
                title: Text(_files[i].name),
                trailing: IconButton(
                  tooltip: 'Retirer',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _files.removeAt(i)),
                ),
              ),
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _saving ? null : _add,
        icon: const Icon(Icons.add),
        label: const Text('Ajouter des PDF'),
      ),
    );
  }
}
