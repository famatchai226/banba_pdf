import 'package:banba_pdf/controllers/library_controller.dart';
import 'package:banba_pdf/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late StorageService storage;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = await StorageService.create();
  });

  test('open place le fichier en tête et ne crée pas de doublon', () async {
    final lib = LibraryController(storage);
    lib.open('/a.pdf', 'a.pdf');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    lib.open('/b.pdf', 'b.pdf');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    lib.open('/a.pdf', 'a.pdf');
    expect(lib.recents.map((e) => e.path), ['/a.pdf', '/b.pdf']);
  });

  test('limite les récents à maxRecents', () {
    final lib = LibraryController(storage);
    for (var i = 0; i < LibraryController.maxRecents + 5; i++) {
      lib.open('/$i.pdf', '$i.pdf');
    }
    expect(lib.recents.length, LibraryController.maxRecents);
  });

  test('dernière page et marque-pages sont persistés', () {
    final lib = LibraryController(storage);
    lib.open('/a.pdf', 'a.pdf');
    lib.updateLastPage('/a.pdf', 7);
    expect(lib.toggleBookmark('/a.pdf', 5), isTrue);
    expect(lib.toggleBookmark('/a.pdf', 2), isTrue);
    expect(lib.toggleBookmark('/a.pdf', 5), isFalse);
    expect(lib.toggleBookmark('/a.pdf', 9), isTrue);

    final reloaded = LibraryController(storage).find('/a.pdf')!;
    expect(reloaded.lastPage, 7);
    expect(reloaded.bookmarks, [2, 9]);
  });

  test('updatePageCount est persisté et calcule la progression', () {
    final lib = LibraryController(storage);
    lib.open('/a.pdf', 'a.pdf');
    expect(lib.find('/a.pdf')!.progress, isNull);
    lib.updateLastPage('/a.pdf', 5);
    lib.updatePageCount('/a.pdf', 20);

    final reloaded = LibraryController(storage).find('/a.pdf')!;
    expect(reloaded.pageCount, 20);
    expect(reloaded.progress, 0.25);
  });

  test('relit un ancien JSON sans pageCount', () async {
    SharedPreferences.setMockInitialValues({
      'pdf_entries': '[{"path":"/old.pdf","name":"old.pdf","lastPage":3,"lastOpened":"2026-01-01T00:00:00.000","bookmarks":[1]}]',
    });
    final lib = LibraryController(await StorageService.create());
    final e = lib.find('/old.pdf')!;
    expect(e.pageCount, 0);
    expect(e.lastPage, 3);
    expect(e.bookmarks, [1]);
  });

  test('search filtre par nom sans tenir compte de la casse', () {
    final lib = LibraryController(storage);
    lib.open('/1.pdf', 'Rapport Annuel.pdf');
    lib.open('/2.pdf', 'facture.pdf');
    expect(lib.search('rapport').map((e) => e.path), ['/1.pdf']);
    expect(lib.search('  ').length, 2);
    expect(lib.search('zzz'), isEmpty);
  });

  test(
    'updatePosition : différé, sans reconstruire, enregistré par flush',
    () async {
      final lib = LibraryController(storage);
      lib.open('/t.xlsx', 't.xlsx');
      var notified = 0;
      lib.addListener(() => notified++);
      lib.updatePosition('/t.xlsx', 120, 2);
      lib.updateLastPage('/t.xlsx', 130);
      expect(notified, 0);
      // Pas encore écrit.
      expect(LibraryController(storage).find('/t.xlsx')!.lastSection, 0);
      lib.flush();
      expect(notified, 1);
      final e = LibraryController(storage).find('/t.xlsx')!;
      expect(e.lastSection, 2);
      expect(e.lastPage, 130);
    },
  );

  test('la position est aussi écrite après le délai', () async {
    final lib = LibraryController(storage);
    lib.open('/a.pdf', 'a.pdf');
    lib.updateLastPage('/a.pdf', 9);
    await Future<void>.delayed(
      LibraryController.saveDelay + const Duration(milliseconds: 100),
    );
    expect(LibraryController(storage).find('/a.pdf')!.lastPage, 9);
  });

  test('remove prévient onRemoved', () {
    final removed = <String>[];
    final lib = LibraryController(storage, onRemoved: removed.add);
    lib.open('/a.pdf', 'a.pdf');
    lib.remove('/a.pdf');
    expect(removed, ['/a.pdf']);
  });

  test('ancien JSON sans lastSection', () async {
    SharedPreferences.setMockInitialValues({
      'pdf_entries': '[{"path":"/o.xlsx","name":"o.xlsx","lastPage":4,"lastOpened":"2026-01-01T00:00:00.000"}]',
    });
    final e = LibraryController(await StorageService.create()).find('/o.xlsx')!;
    expect(e.lastSection, 0);
    expect(e.lastPage, 4);
  });
}
