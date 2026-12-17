import 'dart:convert';
import 'dart:io';

import 'package:banba_pdf/main.dart' as app;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';

import '../test/helpers/sample_files.dart';
import '../test/helpers/xls_builder.dart';

/// Tests sur appareil : ouvre chaque type de fichier via l'accueil, fait
/// défiler, cherche, revient. Mesure les temps de chargement.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;

  Future<String> write(String name, List<int> bytes) async {
    final f = File(p.join(dir.path, name));
    await f.writeAsBytes(bytes, flush: true);
    return f.path;
  }

  Future<void> setRecents(List<String> paths) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    final now = DateTime.now();
    await prefs.setString(
      'pdf_entries',
      jsonEncode([
        for (var i = 0; i < paths.length; i++)
          {
            'path': paths[i],
            'name': p.basename(paths[i]),
            'lastPage': 1,
            'lastOpened':
                now.subtract(Duration(minutes: i)).toIso8601String(),
          },
      ]),
    );
  }

  /// Attend [finder] en laissant tourner l'appli (isolats, rendu PDF…).
  Future<Duration> waitFor(WidgetTester tester, Finder finder,
      {Duration timeout = const Duration(seconds: 60)}) async {
    final sw = Stopwatch()..start();
    while (finder.evaluate().isEmpty) {
      if (sw.elapsed > timeout) {
        fail('Délai dépassé (${timeout.inSeconds} s) en attendant $finder');
      }
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    return sw.elapsed;
  }

  Future<void> settle(WidgetTester tester, [int ms = 600]) async {
    await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    await tester.pump();
  }

  Future<void> openCard(WidgetTester tester, String name) async {
    final card = find.text(name);
    await tester.scrollUntilVisible(card, 300,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(card);
    await tester.pump();
  }

  Future<void> search(WidgetTester tester, String query, String status) async {
    await tester.tap(find.byTooltip('Rechercher').last);
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, query);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    final t = await waitFor(tester, find.text(status),
        timeout: const Duration(seconds: 30));
    debugPrint('  recherche « $query » : ${t.inMilliseconds} ms');
    await tester.tap(find.byIcon(Icons.arrow_back).last);
    await tester.pump();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.pageBack();
    await settle(tester);
  }

  setUpAll(() async {
    dir = Directory(
        p.join((await getApplicationDocumentsDirectory()).path, 'pdfs'));
    await dir.create(recursive: true);
  });

  testWidgets('chaque format s\'ouvre, défile et se recherche',
      (tester) async {
    final files = {
      'grand.xlsx': bigXlsx(),
      'ancien.xls': buildXls(),
      'clients.csv': utf8.encode(sampleCsv()),
      'rapport.docx': sampleDocx(),
      'notes.md': utf8.encode(sampleMarkdown()),
      'livre.pdf': samplePdf(pages: 5),
    };
    final paths = [
      for (final e in files.entries) await write(e.key, e.value),
    ];
    await setRecents(paths);

    app.main();
    await waitFor(tester, find.text('grand.xlsx'));

    // --- Excel (.xlsx), grande feuille
    await openCard(tester, 'grand.xlsx');
    var t = await waitFor(tester, find.text('Colonne 0'));
    debugPrint('grand.xlsx (20 000 × 30) chargé en ${t.inMilliseconds} ms');
    for (var i = 0; i < 5; i++) {
      await tester.drag(find.byType(TableView), const Offset(-400, -1500));
      await settle(tester, 150);
    }
    await search(tester, 'Aiguille', '1/1'); // change de feuille
    await back(tester);

    // --- Excel 97-2003 (.xls)
    await openCard(tester, 'ancien.xls');
    t = await waitFor(tester, find.text('abcdef'));
    debugPrint('ancien.xls chargé en ${t.inMilliseconds} ms');
    expect(find.text('01/01/2024'), findsOneWidget);
    await search(tester, 'calc', '1/1');
    await back(tester);

    // --- CSV
    await openCard(tester, 'clients.csv');
    t = await waitFor(tester, find.text('Client 1'));
    debugPrint('clients.csv (5 000 lignes) chargé en ${t.inMilliseconds} ms');
    await search(tester, 'Zèbreville', '1/1');
    await back(tester);

    // --- Word
    await openCard(tester, 'rapport.docx');
    t = await waitFor(tester, find.text('Rapport Banba'));
    debugPrint('rapport.docx chargé en ${t.inMilliseconds} ms');
    for (var i = 0; i < 5; i++) {
      await tester.fling(find.byType(Scrollable).last, const Offset(0, -2000), 3000);
      await settle(tester, 300);
    }
    await search(tester, 'zèbre', '1/1');
    await back(tester);

    // --- Markdown
    await openCard(tester, 'notes.md');
    t = await waitFor(tester, find.text('Notes Banba'));
    debugPrint('notes.md chargé en ${t.inMilliseconds} ms');
    await search(tester, 'zèbre', '1/1');
    await back(tester);

    // --- PDF
    await openCard(tester, 'livre.pdf');
    t = await waitFor(tester, find.text('1 / 5'));
    debugPrint('livre.pdf chargé en ${t.inMilliseconds} ms');
    await search(tester, 'Banba', '1/5');
    await back(tester);

    // Retour à l'accueil : progression enregistrée.
    expect(find.text('Banba PDF'), findsOneWidget);
  });

  testWidgets('accueil avec 20 PDF : miniatures sans saturer la mémoire',
      (tester) async {
    final paths = [
      for (var i = 1; i <= 20; i++)
        await write('doc_$i.pdf', samplePdf(pages: 3, word: 'Doc $i')),
    ];
    await setRecents(paths);
    app.main();
    await waitFor(tester, find.text('doc_1.pdf'));
    // Laisse le temps de générer les miniatures visibles.
    await waitFor(tester, find.byType(Image));
    await settle(tester, 3000);
    // Défile toute la liste.
    for (var i = 0; i < 6; i++) {
      await tester.fling(find.byType(Scrollable).first, const Offset(0, -1500), 3000);
      await settle(tester, 800);
    }
    await waitFor(tester, find.text('doc_20.pdf'));
    // Ouvre et referme un PDF depuis le bas de la liste.
    await openCard(tester, 'doc_20.pdf');
    await waitFor(tester, find.text('1 / 3'));
    await back(tester);
    expect(find.byType(Image), findsWidgets);
  });
}
