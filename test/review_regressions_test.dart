import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive_io.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/main.dart';
import 'package:my_notes/models/app_settings.dart';
import 'package:my_notes/models/enums.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/models/note_page.dart';
import 'package:my_notes/models/study_models.dart';
import 'package:my_notes/screens/editor_screen.dart';
import 'package:my_notes/screens/library_screen.dart';
import 'package:my_notes/services/backup_service.dart';
import 'package:my_notes/services/ocr_service.dart';
import 'package:my_notes/services/pdf_service.dart';
import 'package:my_notes/services/storage_service.dart';
import 'package:my_notes/utils/page_export_renderer.dart';
import 'package:my_notes/utils/stroke_utils.dart';
import 'package:my_notes/widgets/editor/split_reference_pane.dart';
import 'package:my_notes/widgets/ink_canvas_painter.dart';
import 'package:my_notes/widgets/notebook_cover_widget.dart';
import 'package:my_notes/widgets/paper_painter.dart';

Notebook book(NotePage page) => Notebook(
  id: 'a',
  title: 'Active',
  pages: [page],
  createdAtMs: 1,
  updatedAtMs: 1,
);

class _Store extends StorageService {
  Notebook saved = book(NotePage(id: 'page'));
  final pending = <Completer<void>>[];
  @override
  Future<AppSettings> loadSettings() async => AppSettings();
  @override
  Future<void> saveSettings(AppSettings settings) {
    final c = Completer<void>();
    pending.add(c);
    return c.future;
  }

  @override
  Future<List<Notebook>> loadSummaries() async => [
    saved,
    saved.copyWith(id: 'b', title: 'Other', tags: [], isTrashed: false),
    saved.copyWith(id: 'c', title: 'Deleted', tags: [], isTrashed: true),
  ];
  @override
  Future<List<FolderItem>> loadFolders() async => [];
  @override
  Future<({Map<String, dynamic> shapes, bool hasWords})>
  openCaseMemory() async => (shapes: <String, dynamic>{}, hasWords: false);
  @override
  Future<void> saveNotebook(Notebook notebook) async {
    saved = notebook;
  }
}

void screen(WidgetTester t) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1280, 900);
  addTearDown(t.view.reset);
}

Future<Offset Function(double, double)> _editor(
  WidgetTester t,
  _Store store,
  PenToolType tool,
) async {
  screen(t);
  await t.pumpWidget(
    MaterialApp(
      home: EditorScreen(
        notebook: store.saved,
        allNotebooks: [store.saved],
        settings: AppSettings(
          penPresets: [
            PenPresetSlot(
              id: 'p',
              tool: tool,
              width: 3,
              colorValue: 0xff000000,
              opacity: .95,
            ),
          ],
        ),
        storage: store,
        pdfService: PdfService(store),
        ocrService: OcrService(store),
        onSettingsChanged: (_) {},
      ),
    ),
  );
  await t.pumpAndSettle();
  final box = t.renderObject<RenderBox>(
    find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is PaperPainter,
    ),
  );
  return (x, y) => box.localToGlobal(Offset(x, y));
}

Future<void> gesture(WidgetTester t, List<Offset> path) async {
  final pen = await t.startGesture(
    path.first,
    kind: ui.PointerDeviceKind.stylus,
  );
  for (final p in path.skip(1)) {
    await pen.moveTo(p);
  }
  await pen.up();
  await t.pump(const Duration(milliseconds: 500));
}

InkStroke line() => InkStroke(
  id: 'line',
  tool: PenToolType.ballpoint,
  colorValue: 0xff000000,
  width: 3,
  points: const [StrokePoint(x: 100, y: 120), StrokePoint(x: 130, y: 120)],
);

void main() {
  test('erase only painted outlines, filled areas and swept edges', () {
    ShapeElement shape(ShapeKind k) => ShapeElement(
      id: 's',
      kind: k,
      x1: 0,
      y1: 0,
      x2: 200,
      y2: 200,
      strokeColorValue: 0xff000000,
    );
    for (final k in [
      ShapeKind.rectangle,
      ShapeKind.ellipse,
      ShapeKind.triangle,
    ]) {
      expect(
        StrokeUtils.shapeIntersectsEraser(shape(k), [
          const Offset(100, 100),
        ], 8),
        isFalse,
      );
      expect(
        StrokeUtils.shapeIntersectsEraser(shape(k), [
          const Offset(100, -20),
          const Offset(100, 30),
        ], 8),
        isTrue,
      );
      expect(
        StrokeUtils.shapeIntersectsEraser(
          shape(k).copyWith(fillColorValue: 0xff000000),
          [const Offset(100, 100)],
          8,
        ),
        isTrue,
      );
    }
    for (final k in [ShapeKind.line, ShapeKind.arrow, ShapeKind.axes]) {
      expect(
        StrokeUtils.shapeIntersectsEraser(shape(k), [const Offset(30, 160)], 8),
        isFalse,
      );
      expect(
        StrokeUtils.shapeIntersectsEraser(shape(k), [
          const Offset(100, 100),
        ], 8),
        isTrue,
      );
    }
    final diamond = const ShapeElement(
      id: "d",
      x1: 0,
      y1: 0,
      x2: 200,
      y2: 200,
      strokeColorValue: 0xff000000,
      kind: ShapeKind.rectangle,
      corners: [Offset(.5, 0), Offset(1, .5), Offset(.5, 1), Offset(0, .5)],
    );
    expect(
      StrokeUtils.shapeIntersectsEraser(diamond, [const Offset(50, 50)], 8),
      isTrue,
    );
    expect(
      StrokeUtils.shapeIntersectsEraser(diamond, [const Offset(0, 0)], 8),
      isFalse,
    );
  });

  testWidgets(
    'partial erase saves a shorter two-point stroke and supports undo',
    (t) async {
      final store = _Store()
        ..saved = book(NotePage(id: 'p', strokes: [line()]));
      final p = await _editor(t, store, PenToolType.eraserPartial);
      await gesture(t, [p(100, 120)]);
      final pts = store.saved.pages.single.strokes.single.points;
      expect(pts, hasLength(2));
      expect(pts.first.x, 122.5);
      await t.tap(find.byTooltip('Undo'));
      await t.pump(const Duration(milliseconds: 500));
      expect(store.saved.pages.single.strokes.single.points.first.x, 100);
    },
  );

  testWidgets('lasso keeps the selected group reachable beyond the page edge', (
    t,
  ) async {
    final store = _Store()..saved = book(NotePage(id: 'p', strokes: [line()]));
    final p = await _editor(t, store, PenToolType.lasso);
    await gesture(t, [
      p(80, 90),
      p(160, 90),
      p(160, 150),
      p(80, 150),
      p(80, 90),
    ]);
    expect(find.byTooltip('Copy Selection'), findsOneWidget);
    await gesture(t, [p(110, 120), p(-300, -300)]);
    final bounds = store.saved.pages.single.strokes.single.bounds;
    expect(bounds.left, closeTo(0, .001));
    expect(bounds.top, closeTo(0, .001));
    expect(bounds.width, line().bounds.width);
  });

  testWidgets('highlighter preserves a preset above 90 percent opacity', (
    t,
  ) async {
    final store = _Store();
    final p = await _editor(t, store, PenToolType.highlighter);
    await gesture(t, [p(100, 120), p(180, 120)]);
    expect(store.saved.pages.single.strokes.single.opacity, .95);
  });

  testWidgets('Trash ignores tags and reload clears a vanished tag', (t) async {
    screen(t);
    final store = _Store();
    store.saved = store.saved.copyWith(tags: ['biology']);
    await t.pumpWidget(MyNotesApp(storage: store));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilterChip, '#biology'));
    await t.pumpAndSettle();
    expect(find.text('Other'), findsNothing);
    await t.tap(find.text('Trash (1)'));
    await t.pumpAndSettle();
    expect(find.text('Deleted'), findsWidgets);
    await t.tap(find.text('All Notes'));
    await t.pumpAndSettle();
    expect(find.text('Other'), findsNothing);
    final cover = t.widget<NotebookCoverWidget>(
      find.byType(NotebookCoverWidget).first,
    );
    cover.onMenuAction('trash');
    await t.pump();
    await t.pumpAndSettle();
    expect(store.saved.isTrashed, isTrue);
    expect(find.text('Other'), findsWidgets);
    expect(find.text('All Tags'), findsNothing);
  });

  testWidgets(
    'failed settings writes restore only the last committed version',
    (t) async {
      screen(t);
      final store = _Store();
      await t.pumpWidget(MyNotesApp(storage: store));
      await t.pumpAndSettle();
      LibraryScreen library() => t.widget(find.byType(LibraryScreen));
      final first = library().settings.copyWith(eraserRadius: 20);
      library().onSettingsChanged(first);
      library().onSettingsChanged(first.copyWith(eraserRadius: 24));
      store.pending.first.completeError(StateError('first failed'));
      await t.pumpAndSettle();
      expect(library().settings.eraserRadius, 24);
      store.pending.last.complete();
      await t.pump();
      library().onSettingsChanged(first);
      library().onSettingsChanged(first.copyWith(eraserRadius: 30));
      store.pending[2].completeError(StateError('third failed'));
      store.pending[3].completeError(StateError('fourth failed'));
      await t.pumpAndSettle();
      expect(library().settings.eraserRadius, 24);
    },
  );

  testWidgets('split pane puts ink above sticky notes and masks answers last', (
    t,
  ) async {
    screen(t);
    final nb = book(
      NotePage(
        id: 'p',
        strokes: [line()],
        stickyNotes: const [
          StickyNoteElement(id: 's', x: 60, y: 60, text: 'Reminder'),
        ],
        tapes: const [
          RecallTapeElement(
            id: 't',
            x: 80,
            y: 100,
            width: 110,
            height: 50,
            colorValue: 0x406366f1,
          ),
          RecallTapeElement(
            id: 'u',
            x: 80,
            y: 200,
            width: 110,
            height: 50,
            revealed: true,
          ),
        ],
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SplitReferencePane(
            storage: _Store(),
            initialNotebook: nb,
            availableNotebooks: [nb],
            onClose: () {},
          ),
        ),
      ),
    );
    final stack = t.widget<Stack>(
      find.byWidgetPredicate(
        (w) =>
            w is Stack &&
            w.children.any(
              (c) =>
                  c is Positioned &&
                  c.child is CustomPaint &&
                  (c.child as CustomPaint).painter is InkCanvasPainter,
            ),
      ),
    );
    final layers = stack.children.cast<Positioned>();
    final ink = layers.indexWhere(
      (p) =>
          p.child is CustomPaint &&
          (p.child as CustomPaint).painter is InkCanvasPainter,
    );
    expect(
      layers.indexWhere((p) => p.left == 60),
      inInclusiveRange(0, ink - 1),
    );
    final tapes = layers.skip(ink + 1).where((p) => p.child is DecoratedBox);
    expect(tapes, hasLength(2));
    double alpha(Positioned p) =>
        ((p.child as DecoratedBox).decoration as BoxDecoration).color!.a;
    expect(alpha(tapes.first), 1);
    expect(alpha(tapes.last), closeTo(.16, .001));
  });

  test(
    'ZIP restore rejects malformed ink instead of silently losing points',
    () async {
      final dir = await Directory.systemTemp.createTemp('ink_restore_');
      final store = StorageService(customRootDir: dir);
      addTearDown(() async {
        await store.close();
        await dir.delete(recursive: true);
      });
      for (final bad in [
        null,
        'missing',
        {'x': 1},
      ]) {
        final data = book(NotePage(id: 'p', strokes: [line()])).toJson();
        data['pages'][0]['strokes'][0]['points'] = [
          {'x': 1, 'y': 1},
          bad,
        ];
        final bytes = utf8.encode(jsonEncode(data));
        final archive = Archive()
          ..addFile(ArchiveFile('notebook.json', bytes.length, bytes));
        final file = await File(
          '${dir.path}/test.zip',
        ).writeAsBytes(ZipEncoder().encode(archive));
        await expectLater(
          BackupService(store).importBackupZip(file.path),
          throwsFormatException,
        );
        expect(await store.loadSummaries(), isEmpty);
      }
    },
  );

  test(
    'PDF stays anchored on growth and sticky text does not escape exported bounds',
    () async {
      final initial = NotePage(
        id: 'p',
        width: 200,
        height: 100,
        pdfBackgroundFile: 'source.png',
      );
      final page = NotePage.fromJson(
        initial.copyWith(height: 200).toJson(),
      ).copyWith(height: 300);
      expect(page.pdfBackgroundHeight, 100);
      final dir = await Directory.systemTemp.createTemp('paper_');
      addTearDown(() => dir.delete(recursive: true));
      final source = File('${dir.path}/source.png');
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.red, BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(200, 100);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await source.writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
      picture.dispose();
      final bytes = await PageExportRenderer.renderPageToPngBytes(
        page.copyWith(
          stickyNotes: [
            StickyNoteElement(
              id: 's',
              x: 5,
              y: 110,
              width: 170,
              height: 50,
              text: 'WIDE TEXT\n' * 12,
            ),
          ],
        ),
        resolveAssetFile: (_) async => source,
        pixelRatio: 1,
      );
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final pixels = await frame.image.toByteData();
      final bg = page.paperColor.background.toARGB32();
      int color(int x, int y) => pixels!.getUint32(4 * (y * 200 + x)) >>> 8;
      expect(color(10, 95), Colors.red.toARGB32() & 0xffffff);
      expect(color(190, 105), bg & 0xffffff);
      final outside = <int>{
        for (var y = 162; y < 300; y++)
          for (var x = 0; x < 200; x++) color(x, y),
      };
      expect(outside, {bg & 0xffffff});
      frame.image.dispose();
      codec.dispose();
    },
  );
}
