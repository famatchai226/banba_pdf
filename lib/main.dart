import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'controllers/library_controller.dart';
import 'controllers/settings_controller.dart';
import 'screens/home_screen.dart';
import 'services/storage_service.dart';
import 'services/thumbnail_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final storage = await StorageService.create();
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => LibraryController(
            storage,
            onRemoved: ThumbnailService.instance.delete,
          )..pruneMissing(),
        ),
        ChangeNotifierProvider(create: (_) => SettingsController(storage)),
      ],
      child: const BanbaPdfApp(),
    ),
  );
}

class BanbaPdfApp extends StatelessWidget {
  const BanbaPdfApp({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = context.watch<SettingsController>().darkMode;
    const seed = Colors.indigo;
    return MaterialApp(
      title: 'Banba PDF',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.light),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      home: const HomeScreen(),
    );
  }
}
