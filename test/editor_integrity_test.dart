import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/app_settings.dart';
import 'package:my_notes/models/enums.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/models/note_page.dart';
import 'package:my_notes/models/page_fragment.dart';
import 'package:my_notes/models/study_models.dart';
import 'package:my_notes/screens/editor_screen.dart';
import 'package:my_notes/screens/library_screen.dart';
import 'package:my_notes/services/ocr_service.dart';
import 'package:my_notes/services/pdf_service.dart';
import 'package:my_notes/services/storage_service.dart';
import 'package:my_notes/widgets/editor/page_elements_layer.dart';
import 'package:my_notes/widgets/editor/page_manager_sheet.dart';
import 'package:my_notes/widgets/notebook_cover_widget.dart';

Notebook book(List<NotePage> pages) => Notebook(
  id: 'book',
  title: 'Regression',
  createdAtMs: 1,
  updatedAtMs: 1,
  pages: pages,
);

class _Storage extends StorageService {
  final opening = Completer<Notebook?>();
  int opens = 0;
  Notebook saved = book([NotePage(id: 'one'), NotePage(id: 'two')]);
  @override
  Future<List<Notebook>> loadSummaries() async => [saved];
  @override
  Future<List<FolderItem>> loadFolders() async => [];
  @override
  Future<({Map<String, dynamic> shapes, bool hasWords})>
  openCaseMemory() async => (shapes: <String, dynamic>{}, hasWords: false);
  @override
  Future<Notebook?> loadNotebook(String notebookId, {bool lazy = false}) async {
    opens++;
    return opens == 1 ? opening.future : saved;
  }

  @override
  Future<void> saveNotebook(Notebook notebook) async {
    saved = Notebook.fromJson(notebook.toJson());
  }
}

class _Reader extends OcrService {
  _Reader(super.storage);
  final gate = Completer<void>();
  int calls = 0;

  @override
  bool get isSupported => true;
  @override
  Future<bool> ensureDigitalInkModelReady({String languageCode = 'en'}) async =>
      true;
  @override
  Future<List<RecognizedHandwritingLine>> recognizeHandwritingLines({
    required List<InkStroke> strokes,
    String languageCode = 'en',
    void Function(String status)? onStatus,
    bool protection = false,
  }) async {
    calls++;
    await gate.future;
    return [
      RecognizedHandwritingLine(
        text: 'Cat',
        bounds: strokes.first.bounds,
        strokes: strokes,
      ),
    ];
  }
}

InkStroke ink(String id, double x) => InkStroke(
  id: id,
  tool: PenToolType.fountain,
  colorValue: 1,
  width: 2,
  points: [
    StrokePoint(x: x, y: 20),
    StrokePoint(x: x + 8, y: 48),
  ],
);

void screen(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 800);
  addTearDown(tester.view.reset);
}

Future<void> _editor(
  WidgetTester tester,
  _Storage storage,
  _Reader reader,
) async {
  screen(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: EditorScreen(
        notebook: storage.saved,
        allNotebooks: [storage.saved],
        settings: AppSettings(),
        storage: storage,
        pdfService: PdfService(storage),
        ocrService: reader,
        onSettingsChanged: (_) {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  var count = 0;
  String nextId() => 'fresh-${count++}';
  final raw = ink('raw', 10);
  final first = ink('a', 30), second = ink('b', 45);
  final conversion = InkConversion(
    'Cat',
    {'a', 'b'},
    [raw],
    first.points.first,
    caseStyle: 'cleanCursive',
  );
  final original = NotePage(
    id: 'p',
    strokes: [first, second],
    conversions: [conversion],
    ocrText: 'legacy Cat',
    bookmarkTitle: 'Topic',
  );

  test(
    'a pasted conversion survives deleting the source, reload and restore',
    () {
      final clip = PageFragment.whole(original);
      final pasted = clip.copy(nextId, offset: 28);
      final both = pasted.appendTo(original);
      expect(both.ocrText, 'legacy Cat Cat');
      final remaining = both.copyWith(strokes: pasted.strokes);
      final page = NotePage.fromJson(remaining.toJson());
      expect(page.ocrText, 'legacy Cat');
      expect(page.searchableText, contains('Cat'));
      final copy = page.conversions.single;
      expect(copy.caseStyle, 'cleanCursive');
      expect(copy.ids, page.strokes.map((s) => s.id).toSet());
      expect(copy.source.single.id, isNot(raw.id));
      expect(copy.selectionId, isNot(conversion.selectionId));
      final restored = page.restoreConversion(copy);
      expect(restored.strokes.single.points.first.offset, const Offset(38, 48));
      expect(restored.ocrText, 'legacy');
      expect(original.ocrText, 'legacy Cat');
      final another = clip.copy(nextId, offset: 24);
      expect(
        another.conversions.single.source.single.id,
        isNot(copy.source.single.id),
      );
      expect(another.conversions.single.ids.intersection(copy.ids), isEmpty);
    },
  );

  test('partial stroke selection cannot claim a full conversion', () {
    final clip = PageFragment(
      strokes: [first],
      conversions: [conversion],
      shapes: [],
      textBoxes: [],
      stickyNotes: [],
      images: [],
      tapes: [],
    );
    final page = clip.copy(nextId).appendTo(NotePage(id: 'new'));
    expect(page.strokes, hasLength(1));
    expect(page.conversions, isEmpty);
    expect(page.searchableText, isEmpty);
  });

  test(
    'page copies remap all IDs and preserve content, original ink and assets',
    () {
      final page = original.copyWith(
        pdfBackgroundFile: 'page.png',
        shapes: const [
          ShapeElement(
            id: 'shape',
            kind: ShapeKind.line,
            x1: 1,
            y1: 2,
            x2: 5,
            y2: 6,
            strokeColorValue: 1,
          ),
        ],
        textBoxes: [
          TextElement(id: 'text', x: 5, y: 6, text: 'Auto', originalInk: [raw]),
        ],
        stickyNotes: const [
          StickyNoteElement(id: 'sticky', x: 5, y: 8, text: 'memo'),
        ],
        images: const [
          ImageElement(
            id: 'img',
            x: 1,
            y: 2,
            width: 5,
            height: 7,
            imageFileName: 'photo.png',
          ),
        ],
        tapes: const [
          RecallTapeElement(id: 'tape', x: 1, y: 2, width: 5, height: 7),
        ],
      );
      final copy = NotePage.fromJson(
        PageFragment.duplicatePage(page, nextId).toJson(),
      );
      final ids = [
        copy.id,
        ...copy.strokes.map((s) => s.id),
        copy.shapes.single.id,
        copy.textBoxes.single.id,
        copy.textBoxes.single.originalInk.single.id,
        copy.stickyNotes.single.id,
        copy.images.single.id,
        copy.tapes.single.id,
        copy.conversions.single.source.single.id,
      ];
      expect(ids.toSet(), hasLength(ids.length));
      expect(ids, everyElement(startsWith('fresh-')));
      expect(copy.searchableText, page.searchableText);
      expect(copy.images.single.imageFileName, 'photo.png');
      expect(copy.pdfBackgroundFile, 'page.png');
      expect(
        copy
            .restoreConversion(copy.conversions.single)
            .strokes
            .single
            .points
            .first
            .offset,
        raw.points.first.offset,
      );
    },
  );

  for (final failure in [false, true]) {
    testWidgets(
      'duplicate opens blocked and next open allowed after failure=$failure',
      (tester) async {
        screen(tester);
        final storage = _Storage();
        await tester.pumpWidget(
          MaterialApp(
            home: LibraryScreen(
              storage: storage,
              settings: AppSettings(),
              onSettingsChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        void open() => tester
            .widget<NotebookCoverWidget>(find.byType(NotebookCoverWidget))
            .onTap();
        open();
        open();
        expect(storage.opens, 1);
        storage.opening.complete(failure ? null : storage.saved);
        await tester.pumpAndSettle();
        if (!failure) {
          expect(
            find.byType(EditorScreen, skipOffstage: false),
            findsOneWidget,
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
        open();
        await tester.pumpAndSettle();
        expect(storage.opens, 2);
        expect(find.byType(EditorScreen, skipOffstage: false), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'legacy pages with reused element IDs have independent selection',
    (tester) async {
      final storage = _Storage();
      final page = NotePage(
        id: 'one',
        height: 180,
        textBoxes: const [
          TextElement(id: 'shared', x: 10, y: 20, text: 'hello'),
        ],
      );
      storage.saved = book([page, page.copyWith(id: 'two')]);
      await _editor(tester, storage, _Reader(storage));
      Iterable<PageElementsLayer> layers() =>
          tester.widgetList<PageElementsLayer>(find.byType(PageElementsLayer));
      layers().firstWhere((l) => l.page.id == 'one').onSelectElement('shared');
      await tester.pump();
      expect(layers().where((l) => l.page.id == 'two'), isNotEmpty);
      for (final layer in layers()) {
        expect(
          layer.selectedElementId,
          layer.page.id == 'one' ? 'shared' : null,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final timing in [
    'before timer',
    'during recognition',
    'delete during recognition',
  ]) {
    testWidgets('move or remove the writing page $timing', (tester) async {
      final storage = _Storage();
      final reader = _Reader(storage);
      await _editor(tester, storage, reader);
      await tester.tap(find.byTooltip('Page, Handwriting & Export Options'));
      await tester.pumpAndSettle();
      for (final label in [
        'Live Handwriting Transform',
        'Auto (English + Burmese)',
        'Enable Auto',
      ]) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      final pen = await tester.startGesture(
        const Offset(460, 310),
        kind: PointerDeviceKind.stylus,
      );
      await pen.moveTo(const Offset(483, 355));
      await pen.up();
      if (timing != 'before timer') {
        await tester.pump(const Duration(seconds: 3));
      }
      await tester.tap(find.text('1 / 2'));
      await tester.pumpAndSettle();
      expect(reader.calls, timing == 'before timer' ? 0 : 1);
      final manager = tester.widget<PageManagerSheet>(
        find.byType(PageManagerSheet),
      );
      if (timing.startsWith('delete')) {
        manager.onDeletePage(0);
      } else {
        manager.onMovePage(0, 1);
      }
      await tester.pump(const Duration(seconds: 3));
      expect(reader.calls, 1);
      reader.gate.complete();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      final pages = storage.saved.pages;
      expect(pages.first.id, 'two');
      expect(pages.first.textBoxes, isEmpty);
      if (timing.startsWith('delete')) {
        expect(pages, hasLength(1));
      } else {
        expect(pages.last.id, 'one');
        expect(pages.last.textBoxes.single.text, 'Cat');
        expect(pages.last.textBoxes.single.originalInk, hasLength(1));
        expect(pages.last.strokes, isEmpty);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
