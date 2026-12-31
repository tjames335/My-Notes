import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/enums.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/models/note_page.dart';
import 'package:my_notes/services/storage_service.dart';
import 'package:my_notes/utils/text_placement.dart';
import 'package:my_notes/widgets/editor/page_elements_layer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const source = TextElement(
    id: 'converted',
    x: 196,
    y: 90,
    width: 25,
    height: 20,
    fontSize: 18,
    text: 'Hi',
  );
  test(
    'new conversions avoid both old boxes and other words in this batch',
    () {
      final page = NotePage(
        id: 'p',
        width: 360,
        height: 420,
        textBoxes: [source],
      );
      final placed = <TextElement>[];
      for (final text in ['Hello', 'မြန်မာ', 'Helloမြန်မာ']) {
        final box = TextPlacement.fit(
          source.copyWith(id: text, text: text),
          page,
          TextScaler.noScaling,
          inkBounds: source.rect,
          limitWidth: true,
          placed: placed,
        );
        expect(box.text, text);
        expect(box.rect.right, lessThanOrEqualTo(page.width));
        for (final prior in [source, ...placed]) {
          expect(prior.rect.overlaps(box.rect), isFalse);
        }
        placed.add(box);
      }
    },
  );
  test('edited Unicode wraps and grows at the edge of the page', () {
    final page = NotePage(
      id: 'p',
      width: 230,
      height: 150,
      textBoxes: [source],
    );
    const content = 'Longer edited text\nမြန်မာစာ and English on a second line';
    final box = TextPlacement.fit(
      source.copyWith(text: content),
      page,
      TextScaler.linear(1.6),
    );
    expect(box.text, content);
    expect(box.width, greaterThan(source.width));
    expect(box.height, greaterThan(source.height));
    expect(box.x, greaterThanOrEqualTo(0));
    expect(box.rect.right, lessThanOrEqualTo(page.width));
    expect(box.y, 0);
  });
  test('full page keeps the entire conversion below the last box', () {
    final page = NotePage(
      id: 'p',
      width: 300,
      height: 200,
      textBoxes: [
        source.copyWith(id: 'full', x: 0, y: 0, width: 300, height: 200),
      ],
    );
    final box = TextPlacement.fit(
      source,
      page,
      TextScaler.noScaling,
      inkBounds: source.rect,
    );
    expect(box.y, 200);
    expect(box.text, 'Hi');
  });
  test('fit reserves room for selection border and Myanmar fallback', () {
    final page = NotePage(id: 'p', width: 400, height: 300);
    final box = TextPlacement.fit(
      const TextElement(
        id: 'my',
        x: 20,
        y: 20,
        fontSize: 20,
        text: 'Hello မြန်မာစာ',
      ),
      page,
      TextScaler.noScaling,
      inkBounds: const Rect.fromLTWH(20, 20, 180, 32),
    );
    expect(box.fontFamily, 'NotoMyanmar');
    expect(box.width, greaterThanOrEqualTo(40));
    expect(box.height, greaterThanOrEqualTo(36));
    expect(box.rect.right, lessThanOrEqualTo(page.width));
  });

  setUpAll(() async {
    final fontBytes = File(
      'assets/fonts/NotoSansMyanmar.ttf',
    ).readAsBytesSync();
    final loader = FontLoader('NotoMyanmar')
      ..addFont(Future.value(ByteData.sublistView(fontBytes)));
    await loader.load();
  });

  for (final (language, text) in [
    ('Myanmar', 'မြန်မာနိုင်ငံရဲ့'),
    ('Auto English', 'discrete maths'),
  ]) {
    testWidgets(
      'PageElementsLayer keeps $language visible in fitted and narrow boxes',
      (tester) async {
        final page = NotePage(id: 'p', width: 794, height: 1123);
        final storage = StorageService();

        for (final fontSize in [18.0, 24.0, 32.0, 42.0]) {
          for (final scaler in [
            TextScaler.noScaling,
            TextScaler.linear(1.15),
            TextScaler.linear(1.3),
          ]) {
            final fitted = TextPlacement.fit(
              TextElement(
                id: language,
                x: 60,
                y: 180,
                fontSize: fontSize,
                text: text,
              ),
              page,
              scaler,
              inkBounds: Rect.fromLTWH(60, 180, 280, fontSize / 0.65),
              limitWidth: true,
            );
            // A previously saved one-line conversion can be narrower than its
            // current font metrics. Exercise the actual converted-text path.
            final saved = fitted.copyWith(
              width: fitted.width * .8,
              height:
                  (scaler.scale(fitted.fontSize) * 1.35).ceilToDouble() + 16,
              originalInk: [
                InkStroke(
                  id: 'stroke',
                  tool: PenToolType.pencil,
                  colorValue: 0xff000000,
                  width: 2,
                  points: const [],
                ),
              ],
            );
            for (final box in [
              fitted,
              fitted.copyWith(originalInk: saved.originalInk),
              saved,
            ]) {
              await tester.pumpWidget(
                MaterialApp(
                  theme: ThemeData(
                    useMaterial3: true,
                    colorSchemeSeed: const Color(0xFF4F46E5),
                  ),
                  home: MediaQuery(
                    data: MediaQueryData(textScaler: scaler),
                    child: Scaffold(
                      body: SizedBox(
                        width: page.width,
                        height: page.height,
                        child: PageElementsLayer(
                          notebookId: 'nb',
                          page: page.copyWith(textBoxes: [box]),
                          storage: storage,
                          activeTool: PenToolType.pan,
                          studyMode: false,
                          selectedElementId: null,
                          selectedLassoTapeIds: const {},
                          selectedLassoTextIds: const {},
                          selectedLassoStickyIds: const {},
                          selectedLassoImageIds: const {},
                          lassoDelta: Offset.zero,
                          onSelectElement: (_) {},
                          onUpdateTextBox: (_, {bool recordUndo = true}) {},
                          onDeleteTextBox: (_) {},
                          onUpdateStickyNote: (_, {bool recordUndo = true}) {},
                          onDeleteStickyNote: (_) {},
                          onUpdateImage: (_, {bool recordUndo = true}) {},
                          onDeleteImage: (_) {},
                          onUpdateTape: (_, {bool recordUndo = true}) {},
                          onDeleteTape: (_) {},
                          onToggleTapeReveal: (_) {},
                          onEditBegin: () {},
                        ),
                      ),
                    ),
                  ),
                ),
              );
              await tester.pump();
              final ro = tester.renderObject<RenderParagraph>(find.text(text));
              final bounds = ro.getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: text.length),
              );
              final end = bounds.last;
              final origin = tester.getTopLeft(find.byType(PageElementsLayer));
              final corner =
                  ro.localToGlobal(Offset(end.right, end.bottom)) - origin;
              expect(corner.dx, lessThanOrEqualTo(box.rect.right + .01));
              expect(corner.dy, lessThanOrEqualTo(box.rect.bottom + .01));
              final lineCount = bounds.map((b) => b.top.round()).toSet().length;
              expect(
                lineCount,
                1,
                reason:
                    'Expected single line for "$text" at fs=$fontSize scaler=${scaler.scale(10) / 10}',
              );
            }
          }
        }
      },
    );
  }
}
