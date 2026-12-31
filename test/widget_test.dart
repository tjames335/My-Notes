import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/main.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/screens/editor_screen.dart';
import 'package:my_notes/services/ocr_service.dart';
import 'package:my_notes/services/pdf_service.dart';
import 'package:my_notes/services/storage_service.dart';

Future<void> _pumpForIo(WidgetTester tester, Finder target) async {
  for (int i = 0; i < 80; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (target.evaluate().isNotEmpty) return;
  }
}

Future<void> _flushUi(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 60)),
  );
  await tester.pump(const Duration(milliseconds: 120));
  await tester.pump(const Duration(milliseconds: 350));
}

class _CountingOcr extends OcrService {
  _CountingOcr(super.storage);

  int calls = 0;
  bool unsupported = false;
  bool useChannel = false;
  @override
  bool get isSupported => useChannel;

  @override
  Future<List<RecognizedHandwritingLine>> recognizeHandwritingLines({
    required List<InkStroke> strokes,
    String languageCode = 'en',
    void Function(String status)? onStatus,
    bool protection = false,
  }) {
    calls++;
    if (unsupported) {
      return Future.value([
        RecognizedHandwritingLine(
          text: '\u2603',
          bounds: strokes.first.bounds,
          strokes: strokes,
        ),
      ]);
    }
    return super.recognizeHandwritingLines(
      strokes: strokes,
      languageCode: languageCode,
      onStatus: onStatus,
      protection: protection,
    );
  }
}

Future<void> _checkLayouts(WidgetTester tester) async {
  for (final size in const [Size(320, 568), Size(640, 320), Size(1280, 800)]) {
    tester.view.physicalSize = size;
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'Layout at $size');
  }
}

void main() {
  testWidgets('Android drawer insets and notebook fields with keyboard open', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 48);
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('notes_mobile_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final storage = StorageService(customRootDir: dir);
    addTearDown(storage.close);
    await tester.runAsync(storage.loadSummaries);
    await tester.pumpWidget(MyNotesApp(storage: storage));
    await _pumpForIo(tester, find.text('No notebooks found'));
    await tester.tap(find.byIcon(Icons.menu_rounded));
    await _flushUi(tester);
    expect(tester.getTopLeft(find.text('My Notes')).dy, greaterThan(40));
    expect(tester.getBottomLeft(find.text('Settings')).dy, lessThan(742));
    await tester.tap(find.text('Settings'));
    await _flushUi(tester);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile).first).value,
      isTrue,
    );
    await tester.tap(find.text('Smart Ink Protection'));
    await _flushUi(tester);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile).first).value,
      isFalse,
    );
    await tester.tap(find.text('Done'));
    await _flushUi(tester);
    for (var i = 0; i < 12; i++) {
      await _flushUi(tester);
      if (!(await tester.runAsync(
        () => storage.loadSettings(),
      ))!.smartInkProtection) {
        break;
      }
    }
    expect(
      (await tester.runAsync(() => storage.loadSettings()))!.smartInkProtection,
      isFalse,
    );
    await tester.tapAt(const Offset(350, 400));
    await _flushUi(tester);
    await tester.tap(find.text('New Notebook').first);
    await _flushUi(tester);
    tester.view.padding = const FakeViewPadding(top: 32);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await _flushUi(tester);
    final title = tester.getRect(find.text('Notebook Title'));
    final field = tester.getRect(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          )
          .first,
    );
    expect(title.bottom, lessThan(field.top));
    expect(
      title.top,
      greaterThan(tester.getBottomLeft(find.text('New Notebook').last).dy),
    );
    final folder = tester.getRect(find.text('No Folder').last);
    final arrow = tester.getRect(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byIcon(Icons.arrow_drop_down),
          )
          .first,
    );
    expect(arrow.left - folder.right, greaterThan(12));
    expect(folder.bottom, lessThan(500));
    expect(tester.takeException(), isNull);
    tester.view.viewInsets = const FakeViewPadding();
    await tester.tap(find.text('Cancel'));
    await _flushUi(tester);
  });

  testWidgets('Library creates notebook, opens editor, and uses study tools', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final tempDir = Directory.systemTemp.createTempSync('my_notes_widget_');
    addTearDown(() async {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        try {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        } catch (_) {}
      });
    });

    final storage = StorageService(customRootDir: tempDir);
    addTearDown(storage.close);
    await tester.runAsync(storage.loadSummaries);
    await tester.pumpWidget(MyNotesApp(storage: storage));
    await _pumpForIo(tester, find.text('Quick Note'));
    await _pumpForIo(tester, find.text('No notebooks found'));

    expect(find.text('My Notes'), findsOneWidget);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
      'My Notes',
    );
    expect(find.text('Backup All (.zip)'), findsNothing);
    expect(find.text('Restore Backup'), findsNothing);
    await _checkLayouts(tester);
    await tester.tap(find.text('Quick Note'));
    await _pumpForIo(tester, find.text('Palm Reject'));
    await _flushUi(tester);

    expect(find.text('Palm Reject'), findsOneWidget);
    expect(find.text('Study'), findsOneWidget);
    expect(find.text('1 / 1'), findsOneWidget);

    await tester.tap(find.text('Study'));
    await _flushUi(tester);
    expect(find.textContaining('Active Recall Study Mode'), findsOneWidget);

    await tester.tap(find.text('1 / 1'));
    await _pumpForIo(tester, find.text('Pages (1)'));
    await _flushUi(tester);
    await tester.tap(find.text('Add Page at End'));
    await _pumpForIo(tester, find.text('2 / 2'));
    await _flushUi(tester);
    expect(find.text('2 / 2'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.style_outlined));
    await _pumpForIo(tester, find.text('Study Flashcards (0)'));
    await _flushUi(tester);
    expect(find.text('Study Flashcards (0)'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await _flushUi(tester);

    // Navigate back cleanly so EditorScreen flushes save and disposes before teardown
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await _pumpForIo(tester, find.text('My Notes'));
    await _flushUi(tester);
  });

  testWidgets(
    'Editor Add New Page, image move/delete, sticky note writing, and custom color picker work',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync('my_notes_editor_');
      addTearDown(() async {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 150));
          try {
            if (tempDir.existsSync()) {
              tempDir.deleteSync(recursive: true);
            }
          } catch (_) {}
        });
      });

      final storage = StorageService(customRootDir: tempDir);
      addTearDown(storage.close);
      final nb = (await tester.runAsync(() async {
        var created = await storage.createNotebook(title: 'Test Notebook');
        const imgEl = ImageElement(
          id: 'img_1',
          x: 120,
          y: 120,
          width: 200,
          height: 150,
          imageFileName: 'test_img.png',
        );
        created = created.copyWith(
          pages: [
            created.pages.first.copyWith(images: [imgEl]),
          ],
        );
        await storage.saveNotebook(created);
        return created;
      }))!;
      var settings = (await tester.runAsync(() => storage.loadSettings()))!;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (_) => EditorScreen(
                        notebook: nb,
                        allNotebooks: [nb],
                        settings: settings,
                        storage: storage,
                        pdfService: PdfService(storage),
                        ocrService: OcrService(storage),
                        onSettingsChanged: (s) => settings = s,
                      ),
                    ),
                  );
                },
                child: const Text('Open Editor'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Editor'));
      await _pumpForIo(tester, find.text('1 / 1'));
      await _flushUi(tester);

      // 1. Custom color picker supports arbitrary colors
      await tester.tap(find.byTooltip('Pick Any Color (Spectrum / RGB / Hex)'));
      await _pumpForIo(tester, find.text('Pick Any Color'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Hex Color (#RRGGBB)'),
        '#12AB34',
      );
      await tester.tap(find.text('Use Color'));
      await _flushUi(tester);

      // 2. Select Hand/Pan tool, tap image, move it, then delete it
      await tester.tap(find.byIcon(Icons.pan_tool_outlined));
      await _flushUi(tester);

      final imageFinder = find.byIcon(Icons.broken_image_outlined);
      expect(imageFinder, findsOneWidget);
      final beforeCenter = tester.getCenter(imageFinder);

      await tester.drag(imageFinder, const Offset(80, 60));
      await _flushUi(tester);
      final afterCenter = tester.getCenter(imageFinder);
      expect((afterCenter - beforeCenter).dx, greaterThan(40));
      expect((afterCenter - beforeCenter).dy, greaterThan(30));

      // Delete button in floating action chip must be clickable and remove image
      await tester.tap(find.byTooltip('Delete image'));
      await _flushUi(tester);
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);

      // 3. Sticky Note tool opens editor and saves written text
      await tester.tap(find.byIcon(Icons.sticky_note_2_outlined));
      await _flushUi(tester);
      // Tap on the page center to place a sticky note
      await tester.tapAt(const Offset(640, 380));
      await _pumpForIo(tester, find.text('Edit Sticky Note'));
      await tester.enterText(find.byType(TextField), 'Exam formula E=mc2');
      await tester.tap(find.text('Save'));
      await _flushUi(tester);
      expect(find.text('Exam formula E=mc2'), findsOneWidget);

      // 4. "+ Add New Page" button in viewport works!
      // Scroll down until "+ Add New Page" is inside the 800px viewport
      final addBtn = find.text('Add New Page');
      expect(addBtn, findsOneWidget);
      for (int i = 0; i < 5 && tester.getCenter(addBtn).dy > 760; i++) {
        await tester.dragFrom(const Offset(640, 600), const Offset(0, -450));
        await _flushUi(tester);
      }
      expect(tester.getCenter(addBtn).dy, lessThan(780));
      await tester.tap(addBtn);
      await _pumpForIo(tester, find.text('2 / 2'));
      await _flushUi(tester);
      expect(find.text('2 / 2'), findsOneWidget);

      // Navigate back cleanly so EditorScreen flushes save and disposes before teardown
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await _pumpForIo(tester, find.text('Open Editor'));
      await _flushUi(tester);
    },
  );

  testWidgets(
    'Hold Snap handles stylus holds, jitter, release and the off switch',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync('my_notes_snap_');
      addTearDown(() async {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 150));
          try {
            if (tempDir.existsSync()) {
              tempDir.deleteSync(recursive: true);
            }
          } catch (_) {}
        });
      });

      final storage = StorageService(customRootDir: tempDir);
      addTearDown(storage.close);
      final ocr = _CountingOcr(storage);
      var savedNb = (await tester.runAsync(
        () => storage.createNotebook(title: 'Hold Snap Test'),
      ))!;
      var settings = (await tester.runAsync(
        () => storage.loadSettings(),
      ))!.copyWith(palmRejection: true);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (_) => EditorScreen(
                        notebook: savedNb,
                        allNotebooks: [savedNb],
                        settings: settings,
                        storage: storage,
                        pdfService: PdfService(storage),
                        ocrService: ocr,
                        onSettingsChanged: (s) => settings = s,
                      ),
                    ),
                  );
                },
                child: const Text('Open Editor'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Editor'));
      await _pumpForIo(tester, find.text('1 / 1'));
      await _flushUi(tester);

      Future<TestGesture> drawLine() async {
        final pen = await tester.startGesture(
          const Offset(480, 360),
          kind: PointerDeviceKind.stylus,
        );
        await pen.moveTo(const Offset(520, 363));
        await pen.moveTo(const Offset(570, 358));
        await pen.moveTo(const Offset(620, 360));
        return pen;
      }

      final snapped = find.text('Snapped to straight line');
      final quick = await drawLine();
      await tester.pump(const Duration(milliseconds: 1199));
      expect(snapped, findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      expect(snapped, findsOneWidget);
      await quick.up();
      await tester.pump(const Duration(seconds: 3));

      final shaky = await drawLine();
      for (var i = 0; i < 60; i++) {
        await shaky.moveTo(Offset(620, i.isEven ? 362 : 358));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(snapped, findsOneWidget);
      await shaky.up();
      await tester.pump(const Duration(seconds: 3));

      final circle = await tester.startGesture(
        const Offset(560, 300),
        kind: PointerDeviceKind.stylus,
      );
      for (final point in const [
        Offset(605, 319),
        Offset(620, 360),
        Offset(602, 403),
        Offset(560, 420),
        Offset(519, 402),
        Offset(500, 360),
        Offset(517, 318),
        Offset(560, 300),
      ]) {
        await circle.moveTo(point);
      }
      await tester.pump(const Duration(milliseconds: 1200));
      expect(find.text('Snapped to Circle / Oval'), findsOneWidget);
      await circle.up();
      await tester.pump(const Duration(seconds: 3));

      final released = await drawLine();
      await released.up();
      await tester.pump(const Duration(seconds: 2));
      expect(snapped, findsNothing);

      await tester.ensureVisible(find.text('Hold Snap'));
      await tester.tap(find.text('Hold Snap'));
      await tester.pump();
      expect(settings.shapeHoldSnap, isFalse);
      final off = await drawLine();
      await tester.pump(const Duration(seconds: 2));
      expect(snapped, findsNothing);
      await off.up();
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await _pumpForIo(tester, find.text('Open Editor'));
      await _flushUi(tester);
      final saved = (await tester.runAsync(
        () => storage.loadNotebook(savedNb.id),
      ))!;
      expect(saved.pages.first.shapes, hasLength(1));
      expect(saved.pages.first.strokes.map((s) => s.isStraightLine), [
        true,
        true,
        false,
        false,
      ]);
    },
  );

  testWidgets(
    'Menu hides OCR/Convert, supports Live Handwriting Transform and toolbar tools',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync('my_notes_live_');
      addTearDown(() async {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 150));
          try {
            if (tempDir.existsSync()) {
              tempDir.deleteSync(recursive: true);
            }
          } catch (_) {}
        });
      });

      final storage = StorageService(customRootDir: tempDir);
      addTearDown(storage.close);
      final ocr = _CountingOcr(storage);
      var savedNb = (await tester.runAsync(
        () => storage.createNotebook(title: 'Live Handwriting Test'),
      ))!;
      var settings = (await tester.runAsync(
        () => storage.loadSettings(),
      ))!.copyWith(palmRejection: false);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (_) => EditorScreen(
                        notebook: savedNb,
                        allNotebooks: [savedNb],
                        settings: settings,
                        storage: storage,
                        pdfService: PdfService(storage),
                        ocrService: ocr,
                        onSettingsChanged: (s) => settings = s,
                      ),
                    ),
                  );
                },
                child: const Text('Open Editor'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Editor'));
      await _pumpForIo(tester, find.text('1 / 1'));
      await _flushUi(tester);

      // Verify all main toolbar tool buttons in test4-test6 are clickable
      for (final icon in const [
        Icons.edit_rounded,
        Icons.draw_rounded,
        Icons.brush_rounded,
        Icons.create_outlined,
        Icons.border_color_rounded,
        Icons.flare_rounded,
        Icons.auto_fix_high_rounded,
        Icons.cleaning_services_rounded,
        Icons.gesture_rounded,
        Icons.text_fields_rounded,
        Icons.sticky_note_2_outlined,
        Icons.visibility_off_rounded,
        Icons.pan_tool_outlined,
      ]) {
        await tester.tap(find.byIcon(icon).first);
        await tester.pump();
      }

      // Open overflow menu: Recognize Handwriting & Convert Handwriting Style must NOT appear
      await tester.tap(find.byTooltip('Page, Handwriting & Export Options'));
      await _flushUi(tester);
      expect(find.text('Recognize Handwriting (Offline OCR)'), findsNothing);
      expect(find.text('Convert Handwriting Style'), findsNothing);
      expect(find.text('Live Handwriting Transform'), findsOneWidget);

      await tester.tap(find.text('Study AI Helper (BYOK)'));
      await _flushUi(tester);
      expect(find.textContaining('Add typed text'), findsOneWidget);
      final ask = find.ancestor(
        of: find.text('Ask'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      );
      expect(tester.widget<FilledButton>(ask).onPressed, isNull);
      await tester.tap(find.text('Close'));
      await _flushUi(tester);
      await tester.tap(find.byTooltip('Page, Handwriting & Export Options'));
      await _flushUi(tester);

      // Choose handwriting format in advance: Clean Cursive
      await tester.tap(find.text('Live Handwriting Transform'));
      await _pumpForIo(tester, find.text('Enable Clean Cursive'));
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      await tester.tap(find.text('Smart Ink Protection'));
      await tester.pump();
      await tester.ensureVisible(find.text('Clean Cursive'));
      await tester.tap(find.text('Clean Cursive'));
      await _flushUi(tester);
      await tester.tap(find.text('Enable Clean Cursive'));
      await _pumpForIo(
        tester,
        find.textContaining('Live Transform: Clean Cursive'),
      );
      await _flushUi(tester);

      await _checkLayouts(tester);
      expect(settings.smartInkProtection, isFalse);
      expect(find.text('Hold Snap paused'), findsOneWidget);
      // Draw an 'O' loop on the canvas
      final g = await tester.startGesture(const Offset(520, 320));
      await g.moveTo(const Offset(490, 345));
      await g.moveTo(const Offset(490, 385));
      await g.moveTo(const Offset(520, 410));
      await g.moveTo(const Offset(555, 385));
      await g.moveTo(const Offset(555, 345));
      await g.moveTo(const Offset(520, 320));
      await g.up();

      await tester.pump(const Duration(milliseconds: 1100));
      expect(ocr.calls, 0);
      final next = await tester.startGesture(const Offset(700, 320));
      await next.moveTo(const Offset(700, 360));
      await tester.pump(const Duration(seconds: 1));
      expect(ocr.calls, 0);
      await next.up();
      await tester.pump(const Duration(milliseconds: 1999));
      expect(ocr.calls, 0);
      await tester.pump(const Duration(milliseconds: 1));
      expect(ocr.calls, 1);
      await _flushUi(tester);

      ocr.unsupported = true;
      final raw = await tester.startGesture(const Offset(510, 450));
      await raw.moveTo(const Offset(550, 480));
      await raw.up();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.textContaining('Original ink kept'), findsOneWidget);

      // Replace only the platform channel, exercising the real language selection,
      // delay, model management, ink serialization, text layout and persistence.
      const channel = MethodChannel('google_mlkit_digital_ink_recognizer');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var ready = false;
      var requests = 0;
      var automatic = false;
      var testLetter = false;
      final autoCalls = <String>[];
      final captured = <double>[];
      final languages = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        languages.add(args['model'] as String);
        if (call.method == 'vision#manageInkModels') {
          if (args['task'] == 'check') return ready;
          return 'failed';
        }
        if (call.method == 'vision#startDigitalInkRecognizer') {
          requests++;
          if (testLetter) {
            final verified = args['context'] == null;
            final text = args['model'] == 'en'
                ? (verified ? 'P' : 'R')
                : (verified ? 'က' : 'မ');
            return [
              {'text': text, 'score': 0.0},
            ];
          }
          if (automatic) {
            final model = args['model'] as String;
            autoCalls.add(model);
            final count = (args['ink']['strokes'] as List).length;
            final phrase = switch (count) {
              2 => model == 'en' ? 'Notes' : 'က',
              3 => model == 'en' ? 'X' : 'စာအုပ်',
              _ => model == 'en' ? 'Ambiguous' : 'မြန်မာစာ',
            };
            return [
              {'text': phrase, 'score': 0.0},
            ];
          }
          if (args['model'] == 'en') {
            return [
              {'text': 'X', 'score': 0.0},
            ];
          }
          if (args['context'] != null) {
            for (final stroke in args['ink']['strokes']) {
              captured.add(stroke['points'].first['x'] as double);
            }
          }
          return [
            {'text': 'မြန်မာစာ', 'score': 0.0},
          ];
        }
        throw StateError('Unexpected method: ${call.method}');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      ocr.unsupported = false;
      ocr.useChannel = true;
      await tester.tap(find.text('Change'));
      await _flushUi(tester);
      expect(find.text('English'), findsOneWidget);
      await tester.tap(find.text('Burmese'));
      await _flushUi(tester);
      await tester.tap(find.text('Smart Ink Protection'));
      await tester.pump();
      await tester.tap(find.text('Enable Burmese'));
      await _flushUi(tester);
      expect(find.textContaining('Live Transform: Burmese'), findsOneWidget);
      final offline = await tester.startGesture(const Offset(510, 510));
      await offline.moveTo(const Offset(580, 550));
      await offline.up();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(requests, 0);
      expect(find.textContaining('Smart Ink needs English'), findsOneWidget);
      ready = true;
      final ink = await tester.startGesture(const Offset(550, 330));
      await ink.moveTo(const Offset(590, 380));
      await ink.moveTo(const Offset(640, 330));
      await ink.up();
      // A small upper mark drawn last, left of the base stroke.
      final mark = await tester.startGesture(const Offset(545, 320));
      await mark.moveTo(const Offset(553, 315));
      await mark.up();
      await tester.pump(const Duration(milliseconds: 1999));
      expect(requests, 0);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(settings.smartInkProtection, isTrue);
      expect(requests, 4);
      expect(languages.toSet(), {'en', 'my'});
      expect(captured, hasLength(2));
      expect(captured.first, greaterThan(captured.last));
      expect(find.text('မြန်မာစာ'), findsOneWidget);
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(find.text('မြန်မာစာ'), findsNothing);
      await tester.tap(find.byTooltip('Redo'));
      await tester.pump();
      expect(find.text('မြန်မာစာ'), findsOneWidget);

      Future<void> eraseAndUndo(String tool, String label) async {
        await tester.tap(find.byTooltip(tool));
        await _flushUi(tester);
        await tester.tapAt(tester.getCenter(find.text(label)));
        await tester.pump();
        expect(find.text(label), findsNothing);
        await tester.tap(find.byTooltip('Undo'));
        await tester.pump();
        expect(find.text(label), findsOneWidget);
        await tester.tap(find.byTooltip('Redo'));
        await tester.pump();
        expect(find.text(label), findsNothing);
        await tester.tap(find.byTooltip('Undo'));
        await tester.pump();
        expect(find.text(label), findsOneWidget);
      }

      Future<void> checkLetterReview(
        String letter, {
        required bool english,
      }) async {
        testLetter = true;
        final pen = await tester.startGesture(const Offset(790, 530));
        await pen.moveTo(const Offset(802, 568));
        await pen.moveTo(const Offset(820, 530));
        await pen.up();
        await tester.pump(const Duration(seconds: 2));
        await _flushUi(tester);
        await tester.tap(find.text('Review (1)'));
        await _flushUi(tester);
        await tester.tap(find.text(letter));
        await _flushUi(tester);
        expect(find.text('Review (1)'), findsNothing);
        if (english) {
          // English is styled ink; restoring the most recent conversion
          // should reveal the original and be undoable.
          await tester.tap(
            find.byTooltip('Page, Handwriting & Export Options'),
          );
          await _flushUi(tester);
          await tester.tap(find.text('Restore last English ink'));
          await _flushUi(tester);
          await tester.tap(find.byTooltip('Undo'));
          await _flushUi(tester);
        } else {
          expect(find.text(letter), findsOneWidget);
        }
        // Undo the conversion and the original test stroke.
        for (var i = 0; i < 2; i++) {
          await tester.tap(find.byTooltip('Undo'));
          await tester.pump();
        }
        expect(find.text(letter), findsNothing);
        testLetter = false;
      }

      await checkLetterReview('မ', english: false);
      await eraseAndUndo('Stroke Eraser', 'မြန်မာစာ');
      automatic = true;
      languages.clear();
      await tester.tap(find.text('Change'));
      await _flushUi(tester);
      await tester.tap(find.text('Auto (English + Burmese)'));
      await _flushUi(tester);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      await tester.tap(find.text('Enable Auto'));
      await _flushUi(tester);
      expect(languages.toSet(), {'en', 'my'});
      await _checkLayouts(tester);

      Future<void> writeWord(double start, int count) async {
        for (var i = 0; i < count; i++) {
          final x = start + i * 27;
          final pen = await tester.startGesture(Offset(x, 430));
          await pen.moveTo(Offset(x + 10, 465));
          await pen.moveTo(Offset(x + 22, 432));
          await pen.up();
        }
      }

      await writeWord(420, 2);
      await writeWord(530, 3);
      await writeWord(675, 4);
      await tester.pump(const Duration(milliseconds: 1999));
      expect(autoCalls, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      await _flushUi(tester);
      expect(autoCalls.toSet(), {'en', 'my'});
      expect(find.text('Notes'), findsOneWidget);
      expect(find.text('စာအုပ်'), findsOneWidget);
      expect(find.text('Ambiguous'), findsNothing);
      expect(find.textContaining('left uncertain strokes'), findsOneWidget);
      await tester.tap(find.text('Review (1)'));
      await _flushUi(tester);
      expect(find.text('Keep ink'), findsOneWidget);
      await tester.tap(find.text('Ambiguous'));
      await _flushUi(tester);
      expect(find.text('Ambiguous'), findsOneWidget);
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(find.text('Ambiguous'), findsNothing);

      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(find.text('စာအုပ်'), findsNothing);
      await tester.tap(find.byTooltip('Redo'));
      await tester.pump();
      expect(find.text('စာအုပ်'), findsOneWidget);

      await eraseAndUndo('Precision Eraser', 'စာအုပ်');
      await eraseAndUndo('Stroke Eraser', 'Notes');
      expect(find.text('Notes'), findsOneWidget);
      expect(find.text('မြန်မာစာ'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.pan_tool_outlined).first);
      await _flushUi(tester);
      await tester.tap(find.text('Notes'));
      await _flushUi(tester);
      expect(find.byTooltip('Restore original ink'), findsOneWidget);
      await tester.tap(find.byTooltip('Edit text'));
      await _flushUi(tester);
      const edited = 'Longer text မြန်မာစာ after editing with the hand tool';
      await tester.enterText(find.byType(TextField).last, edited);
      await tester.tap(find.text('Apply'));
      await _flushUi(tester);
      expect(find.text(edited), findsOneWidget);
      expect(find.text('Notes'), findsNothing);
      expect(tester.getSize(find.text(edited)).width, greaterThan(80));
      await tester.tap(find.byTooltip('Undo'));
      await _flushUi(tester);
      await tester.tap(find.text('Notes'));
      await _flushUi(tester);
      await tester.tap(find.byTooltip('Restore original ink'));
      await tester.pump();
      expect(find.text('Notes'), findsNothing);
      expect(find.text('စာအုပ်'), findsOneWidget);
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(find.text('Notes'), findsOneWidget);

      // A protected English conversion must still be styled ink, with recovery.
      await tester.tap(find.text('Change'));
      await _flushUi(tester);
      await tester.tap(find.text('English'));
      await _flushUi(tester);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      await tester.tap(find.text('Enable Clean Cursive'));
      await _flushUi(tester);
      autoCalls.clear();
      await writeWord(840, 2);
      await tester.pump(const Duration(milliseconds: 1999));
      expect(autoCalls, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      await _flushUi(tester);
      expect(autoCalls, ['en', 'my', 'en', 'my']);
      await tester.tap(find.byTooltip('Page, Handwriting & Export Options'));
      await _flushUi(tester);
      await tester.tap(find.text('Restore last English ink'));
      await _flushUi(tester);
      await tester.tap(find.byTooltip('Undo'));
      await _flushUi(tester);

      await checkLetterReview('R', english: true);
      // Multiple autosaves may be queued after restore and undo. Wait until
      // navigation confirms that the final save completed before reading it.
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      for (
        var i = 0;
        i < 4 && find.text('Open Editor').evaluate().isEmpty;
        i++
      ) {
        await _pumpForIo(tester, find.text('Open Editor'));
      }
      await _flushUi(tester);
      expect(find.text('Open Editor'), findsOneWidget);

      final reloaded = (await tester.runAsync(
        () => storage.loadNotebook(savedNb.id),
      ))!;
      expect(reloaded.pages.first.strokes, isNotEmpty);
      expect(reloaded.pages.first.ocrText.trim(), isNotEmpty);
      expect(reloaded.pages.first.conversions, hasLength(2));
      final entry = reloaded.pages.first.conversions.last;
      expect(entry.text, 'Notes');
      expect(entry.source, hasLength(2));
      final restored = reloaded.pages.first.restoreConversion(entry);
      expect(restored.conversions, hasLength(1));
      expect(restored.ocrText, isNot(contains('Notes')));
      expect(
        restored.strokes.map((s) => s.id),
        containsAll(entry.source.map((s) => s.id)),
      );
      expect(reloaded.pages.first.ocrText, isNot(contains('\u2603')));
      final remaining = restored.strokes.reversed.skip(2).take(4);
      expect(remaining, hasLength(4));
      expect(remaining.every((stroke) => stroke.points.length == 3), isTrue);
      final boxes = reloaded.pages.first.textBoxes;
      expect(boxes.map((b) => b.text), ['မြန်မာစာ', 'Notes', 'စာအုပ်']);
      expect(boxes.first.fontFamily, 'NotoMyanmar');
      expect(boxes.last.originalInk, hasLength(3));
      expect(boxes[1].originalInk, hasLength(2));
      expect(reloaded.fullSearchText, contains('မြန်မာစာ'));
    },
  );
}
