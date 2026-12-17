# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Response style

- Answer in French.
- Keep answers as short as possible: brief, precise, concise. No preamble, no recap.
- Explanations and choices: use the Pareto principle. Give the 20% that brings 80% of the value first.
- Steps I must do: use ASD-STE100 style. Numbered steps, one action per sentence, imperative verbs, short sentences.
- Code changes: show only what changed, not the whole file.
- Always report a real problem or risk, in one line.

## Work rules

- Every new feature or bug fix gets at least one test in `test/` that proves it works.
- Before saying a task is done, run `flutter analyze` and `flutter test`. Both must pass. Report the result.
- If a test fails, fix the code, not the test, unless the test is wrong. Say which one.
- UI strings stay in French.
- Ask before adding a new package.
- Make small changes, one step at a time.

## Project

Banba PDF — Flutter document reader, **Android only**: PDF plus .txt, .md, .docx, .pptx and spreadsheets (.xlsx, .xls, .csv). Legacy .doc/.ppt are not supported.

## Commands

```
flutter pub get
flutter analyze
flutter test                                   # all tests
flutter test test/sheet_parsers_test.dart     # single file
flutter test --plain-name "limite les récents" # single test by name
flutter run                                    # on connected device/emulator
flutter build apk --release                    # -> build/app/outputs/flutter-apk/app-release.apk
```

## Gotchas

- This Flutter version (3.50+) ships Material as a separate package: import `package:material_ui/material_ui.dart`, not `package:flutter/material.dart`.
- PDF rendering and search use `pdfrx` (PDFium). Search highlights only appear because `PdfTextSearcher.pageTextMatchPaintCallback` is registered in `PdfViewerParams.pagePaintCallbacks`. Night-mode page inversion uses `pageImageColorFilter`.
- `file_picker` 13 uses the static `FilePicker.pickFiles(...)`, which returns a `List<PlatformFile>` (empty if the user cancels).

## Never

- Never open PDFs in the home grid (`PdfDocumentViewBuilder`/`PdfPageView`): it caused memory crashes. Use `ThumbnailService`.
- Never render spreadsheets with Flutter `Table` widgets: they froze on real files. Use `TableView`.
- Never parse xlsx with the `XmlDocument` DOM: stream it with `parseEvents`.
- Never pick the spreadsheet parser by extension: sniff the content.

## Architecture

- **Persistence**: `lib/services/storage_service.dart` is the only persistence layer. `SharedPreferences` holds the `DocEntry` list as one JSON string, plus theme flags. `importFile` copies files into `<appDocs>/pdfs/`; entries are keyed by that copied path.
- **Controllers** (`lib/controllers/`, `ChangeNotifier`s provided in `main.dart` via `provider`):
  - `LibraryController`: recents (max 20, newest first), last page, bookmarks. `updateLastPage`/`updatePosition` are deliberately **silent** (no `notifyListeners`, save debounced by `saveDelay`) so reading never rebuilds the UI. `HomeScreen._openReader` calls `flush()` when a reader is popped. Other mutations save and notify at once.
  - `SettingsController`: dark mode, PDF inversion, text size for non-PDF documents.
- **PDF reader**: `lib/screens/reader_screen.dart` opens at `entry.lastPage`, saves the page in `onPageChanged`, hosts search, bookmarks, go-to-page. `pages_sheet.dart` shows thumbnails and outline. Single tap toggles fullscreen.
- **Open with Banba PDF**: `ACTION_VIEW` intent-filter in `AndroidManifest.xml`. `MainActivity.kt` copies the `content://` URI to `cacheDir/incoming/` and sends `{path, name}` over MethodChannel `banba/open_file` (`getInitialFile` on cold start, `fileOpened` from `onNewIntent`). Dart side: `lib/services/incoming_file_service.dart`.
- **Thumbnails**: `ThumbnailService` renders page 1 of each PDF once to `<appSupport>/thumbs/` (path hash + file size), one PDF at a time. Deleted through `LibraryController.onRemoved`.
- `DocEntry.pageCount` is set in `onViewerReady`; 0 means unknown (keeps old JSON readable).
- **Three readers**, chosen by `DocEntry.kind` (`docKindOf` in `lib/models/doc_entry.dart`):
  - PDF → `ReaderScreen` (pdfrx).
  - Spreadsheets → `SheetReaderScreen`: `TableView` (`two_dimensional_scrollables`), lazy rows and columns, fixed extents so search and resume scroll to `index × extent`. Resume = `lastSection` (sheet) + `lastPage` (row).
  - Others → `DocumentReaderScreen`. Parsed in an isolate (`lib/documents/document_loader.dart`) into `ParsedDocument`, a flat list of `DocBlock`s (`TextBlock`, `TableBlock`, `SectionBlock`, `RuleBlock`), shown in a `ScrollablePositionedList`. Search, resume and progress use block indexes. For these, `lastPage`/`pageCount` = block index + 1 / block count.
- **Parsers**:
  - `text_parsers.dart`: plain text = one block per line; Markdown via the `markdown` AST.
  - `office_parsers.dart`: ZIP + XML (`archive`, `xml`), match elements by local name. Helpers in `ooxml_utils.dart`. Use `xmlRelId` for `r:id` (`p:sldId` also has a plain `id`).
  - `sheet_parsers.dart` (isolate, `loadWorkbook`): ZIP → xlsx, OLE2 → xls, else CSV. `xls_parser.dart` is a hand-written OLE2 + BIFF8 reader; BIFF5, encrypted files and missing streams throw `SheetFormatException` (message shown to user). Dates/percentages from `numberStyleFor` in `sheet_model.dart`. Sparse storage (`SheetBuilder`, max 50 000 rows × 200 columns).

## Scanner and PDF tools

- **Scanner** (`lib/scanner/`, in-house, no ML Kit): `CameraScreen` (`camera`) → `ScanSession` → `ScanReviewScreen` (reorder, crop, rotate, filter) → `buildPdfFromJpegs`. Photos are processed **one at a time** (queue in `ScanSession.addPhoto`) in an isolate, to cap memory. Temp files live in `<tmp>/scan/<id>/` and are deleted by `ScanSession.dispose`.
- `image_processing.dart` (pure Dart, `image` package): `prepareSource` (EXIF orientation, max 2400 px, corner guess), `detectCornersInImage` (Otsu + largest bright region), `warpPerspective` (homography; do not use `copyRectify`, which is bilinear, not perspective), filters (`magic`, gray, Bradley adaptive threshold). Rotation is done by rotating the corner order (`rotateCorners`).
- **PDF editing uses pdfrx only** (`lib/tools/pdf_tools.dart`): `createFromJpegData`, `createNew`, `doc.pages = [...]`, `rotatedBy`, `encodePdf`. Files are written atomically (`.tmp` then rename). Every opened `PdfDocument` is disposed in `finally`.
- **Public copy**: every newly created file (scan, merge, organize copy, OCR .txt) is also copied to `Download/Banba` via `exportWithNotice` (`lib/services/export_service.dart` → MethodChannel `banba/export` → MediaStore in `MainActivity.kt`, no permission on API 29+). The private copy in `<appDocs>/pdfs/` stays the one used by recents. In-place overwrites are not exported.
- After a PDF is rewritten in place, `ReaderScreen` bumps `_revision`, which is part of the `PdfDocumentRefKey`: pdfrx caches documents by key, so the same key would show the old file.
- **OCR**: Tesseract (`flutter_tesseract_ocr`, offline), data `assets/tessdata/{fra,eng}.traineddata` (tessdata_fast) + `assets/tessdata_config.json`. `ocrPdf` uses the native PDF text when a page has some (`hasUsableText`) and only OCRs scanned pages (rendered at 250 dpi). The plugin is discontinued upstream but builds; the fallback is ML Kit Text Recognition.

## Tests

- Controllers: use `SharedPreferences.setMockInitialValues` (no device needed).
- Parsers: build small Office files in memory with `ZipEncoder`. `test/sheet_parsers_test.dart` builds a real BIFF8 .xls (`buildXls`) and has a timed 20 000 × 30 xlsx load test.
- Scanner: `test/image_processing_test.dart` uses synthetic photos (light quad on a dark background). `integration_test/scanner_test.dart` runs scan → PDF, merge, organize and OCR on a device and **does not touch prefs** (unlike `app_test.dart`, which clears the recents).
- Follow these patterns for new tests.