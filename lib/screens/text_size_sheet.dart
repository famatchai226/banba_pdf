import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../controllers/settings_controller.dart';

/// Réglage de la taille du texte (documents et tableaux).
Future<void> showTextSizeSheet(BuildContext context) {
  final settings = context.read<SettingsController>();
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setLocal) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Taille du texte : ${(settings.textScale * 100).round()} %'),
              Row(
                children: [
                  const Icon(Icons.text_fields, size: 16),
                  Expanded(
                    child: Slider(
                      value: settings.textScale,
                      min: SettingsController.minTextScale,
                      max: SettingsController.maxTextScale,
                      divisions: 15,
                      onChanged: (v) {
                        settings.setTextScale(v);
                        setLocal(() {});
                      },
                    ),
                  ),
                  const Icon(Icons.text_fields, size: 28),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
