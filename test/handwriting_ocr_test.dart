import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/enums.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/models/note_page.dart';
import 'package:my_notes/services/handwriting_beautifier.dart';
import 'package:my_notes/services/handwriting_recognizer.dart';
import 'package:my_notes/services/ocr_service.dart';
import 'package:my_notes/services/storage_service.dart';

InkStroke _makeStroke(
  String id,
  List<Offset> pts, {
  PenToolType tool = PenToolType.fountain,
  double width = 3.0,
  double slantShear = 0.0,
}) {
  return InkStroke(
    id: id,
    tool: tool,
    colorValue: 0xFF1A1D24,
    width: width,
    points: [
      for (final p in pts)
        StrokePoint(
          x: p.dx + slantShear * (p.dy - pts.first.dy),
          y: p.dy,
        ),
    ],
  );
}

List<InkStroke> _glyphAt(
  String prefix,
  List<List<Offset>> paths,
  double ox,
  double oy, {
  double w = 36,
  double h = 54,
  double slantShear = 0.0,
  PenToolType tool = PenToolType.fountain,
}) {
  return [
    for (int i = 0; i < paths.length; i++)
      _makeStroke(
        '${prefix}_$i',
        paths[i].map((p) => Offset(ox + p.dx * w, oy + p.dy * h)).toList(),
        slantShear: slantShear,
        tool: tool,
      ),
  ];
}

void main() {
  group('HandwritingRecognizer & OcrService', () {
    test('segments multiple handwritten lines top-to-bottom', () {
      final line1 = _glyphAt('l1', [
        [const Offset(0.2, 0.1), const Offset(0.2, 0.9)],
        [const Offset(0.8, 0.1), const Offset(0.8, 0.9)],
        [const Offset(0.2, 0.5), const Offset(0.8, 0.5)],
      ], 40, 40);
      final line2 = _glyphAt('l2', [
        [const Offset(0.2, 0.1), const Offset(0.2, 0.9), const Offset(0.8, 0.9)],
      ], 40, 150);

      final lines = HandwritingRecognizer.segmentLines([...line2, ...line1]);
      expect(lines.length, 2);
      expect(HandwritingRecognizer.boundsOfStrokes(lines[0]).top, lessThan(100));
      expect(HandwritingRecognizer.boundsOfStrokes(lines[1]).top, greaterThan(120));
    });

    test('recognizes block print letters and digits across styles', () {
      // "HI 24"
      final strokes = <InkStroke>[
        // H
        ..._glyphAt('H', [
          [const Offset(0.2, 0.1), const Offset(0.2, 0.9)],
          [const Offset(0.8, 0.1), const Offset(0.8, 0.9)],
          [const Offset(0.2, 0.5), const Offset(0.8, 0.5)],
        ], 40, 60),
        // I (plain vertical)
        ..._glyphAt('I', [
          [const Offset(0.5, 0.1), const Offset(0.5, 0.9)],
        ], 92, 60),
        // Space -> 2
        ..._glyphAt('2', [
          [
            const Offset(0.24, 0.26),
            const Offset(0.5, 0.1),
            const Offset(0.78, 0.24),
            const Offset(0.72, 0.48),
            const Offset(0.22, 0.88),
            const Offset(0.82, 0.88),
          ],
        ], 170, 60),
        // 4
        ..._glyphAt('4', [
          [const Offset(0.26, 0.12), const Offset(0.2, 0.56), const Offset(0.82, 0.56)],
          [const Offset(0.68, 0.12), const Offset(0.68, 0.9)],
        ], 222, 60),
      ];

      final text = HandwritingRecognizer.recognizeStrokes(strokes);
      expect(text, contains('H'));
      expect(text, contains('2'));
      expect(text, contains('4'));
    });

    test('recognizes slanted/italic handwriting style', () {
      // Slanted "CAT"
      final strokes = <InkStroke>[
        ..._glyphAt('C', [
          [
            const Offset(0.85, 0.22),
            const Offset(0.55, 0.1),
            const Offset(0.22, 0.25),
            const Offset(0.15, 0.5),
            const Offset(0.22, 0.78),
            const Offset(0.55, 0.9),
            const Offset(0.85, 0.78),
          ],
        ], 40, 60, slantShear: -0.28, tool: PenToolType.pencil),
        ..._glyphAt('A', [
          [const Offset(0.1, 0.9), const Offset(0.5, 0.1), const Offset(0.9, 0.9)],
          [const Offset(0.25, 0.6), const Offset(0.75, 0.6)],
        ], 96, 60, slantShear: -0.28, tool: PenToolType.brush),
        ..._glyphAt('T', [
          [const Offset(0.12, 0.12), const Offset(0.88, 0.12)],
          [const Offset(0.5, 0.12), const Offset(0.5, 0.9)],
        ], 152, 60, slantShear: -0.28, tool: PenToolType.ballpoint),
      ];

      final text = HandwritingRecognizer.recognizeStrokes(strokes);
      expect(text.toUpperCase(), 'CAT');
    });

    test('ignores highlighters and recognizes strokes via OcrService', () async {
      final tempDir = await Directory.systemTemp.createTemp('my_notes_ocr_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final storage = StorageService(customRootDir: tempDir);
      final ocr = OcrService(storage);

      final strokes = <InkStroke>[
        // Highlighter should be ignored
        _makeStroke(
          'hl',
          const [Offset(30, 80), Offset(260, 80)],
          tool: PenToolType.highlighter,
          width: 24,
        ),
        // Handwritten "OK"
        ..._glyphAt('O', [
          [
            const Offset(0.5, 0.1),
            const Offset(0.2, 0.28),
            const Offset(0.15, 0.55),
            const Offset(0.3, 0.85),
            const Offset(0.55, 0.9),
            const Offset(0.82, 0.72),
            const Offset(0.85, 0.42),
            const Offset(0.7, 0.16),
            const Offset(0.5, 0.1),
          ],
        ], 40, 50),
        ..._glyphAt('K', [
          [const Offset(0.2, 0.1), const Offset(0.2, 0.9)],
          [const Offset(0.8, 0.1), const Offset(0.22, 0.52), const Offset(0.82, 0.9)],
        ], 96, 50),
      ];

      final page = NotePage(id: 'p1', strokes: strokes);
      final result = await ocr.recognizePageText(notebookId: 'nb1', page: page);
      expect(result.toUpperCase(), 'OK');

      final lines = await ocr.recognizeHandwritingLines(strokes: strokes);
      expect(lines.length, 1);
      expect(lines.first.text.toUpperCase(), 'OK');
      expect(lines.first.bounds.width, greaterThan(20));
    });

    test('Case recovery follows stroke shapes across different words', () {
      final ink = [
        _makeStroke('a', const [Offset(0, 40), Offset(16, 0), Offset(33, 40)]),
        _makeStroke('h1', const [Offset(45, 0), Offset(45, 40)]),
        _makeStroke('h2', const [Offset(74, 0), Offset(74, 40)]),
        _makeStroke('e', const [
          Offset(113, 0), Offset(85, 0), Offset(85, 40), Offset(113, 40),
        ]),
        // Crossbars added later, in reverse order.
        _makeStroke('e2', const [Offset(85, 20), Offset(108, 20)]),
        _makeStroke('h3', const [Offset(45, 20), Offset(74, 20)]),
        _makeStroke('a2', const [Offset(7, 25), Offset(27, 25)]),
      ];
      String recover(String text) =>
          HandwritingRecognizer.restoreEnglishCase(ink, [text]);
      expect(recover('ahe'), 'AHE');
      expect(recover('a he!'), 'A HE!');
      expect(recover('AHE'), 'AHE');
      expect(recover('a+h=e'), 'a+h=e');
      expect(recover('a စာ'), 'a စာ');
      final mixed = [
        ...ink,
        _makeStroke('my', const [Offset(125, 0), Offset(145, 40)]),
      ];
      expect(HandwritingRecognizer.restoreEnglishCase(mixed, ['ahe စာ']), 'AHE စာ');
      final long = [
        for (var i = 0; i < 23; i++)
          for (final stroke in ink) stroke.translate(i * 130.0, 0),
      ];
      expect(HandwritingRecognizer.restoreEnglishCase(long, ['ahe' * 23]), 'AHE' * 23);
    });

    test('All English styles render every capitalization of phd', () {
      for (final style in HandwritingFormatStyle.values) {
        if (style.languageCode != 'en') continue;
        final drawings = <String>{};
        for (final word in [
          'phd', 'phD', 'pHd', 'pHD', 'Phd', 'PhD', 'PHd', 'PHD',
        ]) {
          var id = 0;
          final strokes = HandwritingBeautifier.synthesizeText(
            text: word,
            targetBounds: const Rect.fromLTWH(40, 80, 320, 48),
            style: style,
            colorValue: 0xFF1A1D24,
            baseWidth: 3.0,
            maxPageWidth: 794,
            nextId: () => 'ink_${id++}',
          );
          expect(strokes, isNotEmpty, reason: '$style $word');
          expect(strokes.every((s) => s.tool == style.penTool), isTrue);
          drawings.add(strokes.expand((s) => s.points)
              .map((p) => (p.x, p.y)).join());
        }
        final caps = style == HandwritingFormatStyle.architecturalCaps;
        expect(drawings, hasLength(caps ? 1 : 8), reason: style.label);
      }
    });

    test('Architectural capitalizes consonant words and regular prose', () {
      List<(double, double)> render(String text) {
        var id = 0;
        final strokes = HandwritingBeautifier.synthesizeText(
          text: text,
          targetBounds: const Rect.fromLTWH(40, 80, 320, 48),
          style: HandwritingFormatStyle.architecturalCaps,
          colorValue: 0xFF1A1D24,
          baseWidth: 3.0,
          maxPageWidth: 794,
          nextId: () => 'caps_${id++}',
        );
        return [
          for (final stroke in strokes)
            for (final p in stroke.points) (p.x, p.y),
        ];
      }

      expect(render('gpt'), render('GPT'));
      expect(render('note phD'), render('NOTE PHD'));
      expect(render('solve a+b now'), render('SOLVE a+b NOW'));
      expect(render('solve a + b now'), render('SOLVE a + b NOW'));
    });

    test('HandwritingBeautifier generates clean handwriting formats', () {
      int idGen = 0;
      const bounds = Rect.fromLTWH(40, 80, 320, 48);

      final printStrokes = HandwritingBeautifier.synthesizeText(
        text: 'Hello 2026',
        targetBounds: bounds,
        style: HandwritingFormatStyle.neatPrint,
        colorValue: 0xFF2563EB,
        baseWidth: 3.0,
        maxPageWidth: 794,
        nextId: () => 'p_${idGen++}',
      );
      expect(printStrokes, isNotEmpty);
      expect(printStrokes.first.colorValue, 0xFF2563EB);

      final cursiveStrokes = HandwritingBeautifier.synthesizeText(
        text: 'hello',
        targetBounds: bounds,
        style: HandwritingFormatStyle.cleanCursive,
        colorValue: 0xFF1A1D24,
        baseWidth: 3.0,
        maxPageWidth: 794,
        nextId: () => 'c_${idGen++}',
      );
      // Consecutive lowercase letters connect into 1 flowing cursive stroke
      expect(cursiveStrokes.length, 1);
      expect(cursiveStrokes.first.points.length, greaterThan(30));

      final brushStrokes = HandwritingBeautifier.synthesizeText(
        text: 'Notes',
        targetBounds: bounds,
        style: HandwritingFormatStyle.calligraphyBrush,
        colorValue: 0xFF7C3AED,
        baseWidth: 3.0,
        maxPageWidth: 794,
        nextId: () => 'b_${idGen++}',
      );
      expect(brushStrokes, isNotEmpty);
      expect(brushStrokes.first.tool, PenToolType.brush);

      // Extended symbols & curly quotes are consistently renderable
      for (final ch in ['×', '÷', '√', '^', '−', '&', '%', '\$', '#', '@', '_', '*', '~', '<', '>', '[', ']', '{', '}', '\\', '|', '’', '“', '”']) {
        expect(
          HandwritingBeautifier.canRender(ch, HandwritingFormatStyle.neatPrint),
          isTrue,
          reason: 'Expected $ch to be renderable',
        );
      }

      // Architectural caps preserves variable case for math expressions
      final mathStrokes = HandwritingBeautifier.synthesizeText(
        text: 'a+b',
        targetBounds: bounds,
        style: HandwritingFormatStyle.architecturalCaps,
        colorValue: 0xFF1A1D24,
        baseWidth: 3.0,
        maxPageWidth: 794,
        nextId: () => 'm_${idGen++}',
      );
      final upperMathStrokes = HandwritingBeautifier.synthesizeText(
        text: 'A+B',
        targetBounds: bounds,
        style: HandwritingFormatStyle.architecturalCaps,
        colorValue: 0xFF1A1D24,
        baseWidth: 3.0,
        maxPageWidth: 794,
        nextId: () => 'M_${idGen++}',
      );
      expect(mathStrokes.length, isNot(equals(upperMathStrokes.length)));

      // Operator breathing room: 'a+b' is wider than 'a' + '+' + 'b' without pad
      final tightBounds = HandwritingRecognizer.boundsOfStrokes(
        HandwritingBeautifier.synthesizeText(
          text: 'ab',
          targetBounds: bounds,
          style: HandwritingFormatStyle.neatPrint,
          colorValue: 0xFF1A1D24,
          baseWidth: 3.0,
          maxPageWidth: 794,
          nextId: () => 't_${idGen++}',
        ),
      );
      final plusBounds = HandwritingRecognizer.boundsOfStrokes(
        HandwritingBeautifier.synthesizeText(
          text: 'a+b',
          targetBounds: bounds,
          style: HandwritingFormatStyle.neatPrint,
          colorValue: 0xFF1A1D24,
          baseWidth: 3.0,
          maxPageWidth: 794,
          nextId: () => 'pl_${idGen++}',
        ),
      );
      expect(plusBounds.width - tightBounds.width, greaterThan(48 * 0.44));
    });

    test('OcrService.mergeLineSegments preserves spaces and respects blockers', () {
      final s1 = _makeStroke('s1', const [Offset(0, 10), Offset(50, 50)]);
      final s2 = _makeStroke('s2', const [Offset(55, 10), Offset(110, 50)]);
      final s3 = _makeStroke('s3', const [Offset(112, 10), Offset(116, 50)]);
      final blocker = _makeStroke('blk', const [Offset(125, 10), Offset(155, 50)]);
      final s4 = _makeStroke('s4', const [Offset(165, 10), Offset(220, 50)]);
      final far = _makeStroke('far', const [Offset(320, 10), Offset(370, 50)]);

      RecognizedHandwritingLine seg(String text, InkStroke s) =>
          RecognizedHandwritingLine(
            text: text,
            bounds: HandwritingRecognizer.boundsOfStrokes([s]),
            strokes: [s],
          );

      // Spaced and unspaced mixed segments merge with a single space, punctuation attaches tightly
      final merged = OcrService.mergeLineSegments([
        seg('Hello', s1),
        seg('မြန်မာ', s2),
        seg('။', s3),
      ]);
      expect(merged, hasLength(1));
      expect(merged.single.text, 'Hello မြန်မာ။');
      expect(merged.single.strokes.map((s) => s.id), ['s1', 's2', 's3']);

      // Does not merge across unaccepted/protected strokes or wide column gaps
      final split = OcrService.mergeLineSegments(
        [seg('Hello', s1), seg('မြန်မာ', s2), seg('world', s4), seg('Col', far)],
        unacceptedStrokes: [blocker],
      );
      expect(split.map((l) => l.text), ['Hello မြန်မာ', 'world', 'Col']);

      // Single joined mixed reading gets a space at the script transition
      final joined = OcrService.mergeLineSegments([seg('Helloမြန်မာစာ', s1)]);
      expect(joined.single.text, 'Hello မြန်မာစာ');
    });

    test('HandwritingBeautifier aligns x-height-only words to full-line baseline', () {
      int idGen = 0;
      final xOnly = HandwritingBeautifier.synthesizeText(
        text: 'are',
        targetBounds: const Rect.fromLTWH(40, 100, 100, 24),
        style: HandwritingFormatStyle.neatPrint,
        colorValue: 0xFF1A1D24,
        baseWidth: 3.0,
        maxPageWidth: 794,
        nextId: () => 'x_${idGen++}',
      );
      final fullWord = HandwritingBeautifier.synthesizeText(
        text: 'Happy',
        targetBounds: const Rect.fromLTWH(40, 82, 160, 42),
        style: HandwritingFormatStyle.neatPrint,
        colorValue: 0xFF1A1D24,
        baseWidth: 3.0,
        maxPageWidth: 794,
        nextId: () => 'f_${idGen++}',
      );
      final xBounds = HandwritingRecognizer.boundsOfStrokes(xOnly);
      final fBounds = HandwritingRecognizer.boundsOfStrokes(fullWord);
      // Both words sit close to the same baseline instead of 'are' shrinking/floating
      expect((xBounds.bottom - fBounds.bottom).abs(), lessThan(8.0));

      // Explicit baselineYOverride aligns exact baselines
      final b1 = HandwritingRecognizer.boundsOfStrokes(
        HandwritingBeautifier.synthesizeText(
          text: 'are',
          targetBounds: const Rect.fromLTWH(40, 100, 100, 24),
          style: HandwritingFormatStyle.neatPrint,
          colorValue: 0xFF1A1D24,
          baseWidth: 3.0,
          maxPageWidth: 794,
          nextId: () => 'b1_${idGen++}',
          lineHeightOverride: 40,
          baselineYOverride: 130,
        ),
      );
      final b2 = HandwritingRecognizer.boundsOfStrokes(
        HandwritingBeautifier.synthesizeText(
          text: 'All',
          targetBounds: const Rect.fromLTWH(160, 80, 100, 40),
          style: HandwritingFormatStyle.neatPrint,
          colorValue: 0xFF1A1D24,
          baseWidth: 3.0,
          maxPageWidth: 794,
          nextId: () => 'b2_${idGen++}',
          lineHeightOverride: 40,
          baselineYOverride: 130,
        ),
      );
      expect((b1.bottom - b2.bottom).abs(), lessThan(1.5));
    });

    test('offline HandwritingRecognizer distinguishes lookalikes and attaches i dot', () {
      // 'C' vs 'O'
      final cText = HandwritingRecognizer.recognizeStrokes(_glyphAt('C', [
        [
          const Offset(0.85, 0.22),
          const Offset(0.55, 0.1),
          const Offset(0.22, 0.25),
          const Offset(0.15, 0.5),
          const Offset(0.22, 0.78),
          const Offset(0.55, 0.9),
          const Offset(0.85, 0.78),
        ],
      ], 40, 60));
      final oText = HandwritingRecognizer.recognizeStrokes(_glyphAt('O', [
        [
          const Offset(0.5, 0.1),
          const Offset(0.2, 0.28),
          const Offset(0.15, 0.55),
          const Offset(0.3, 0.85),
          const Offset(0.55, 0.9),
          const Offset(0.82, 0.72),
          const Offset(0.85, 0.42),
          const Offset(0.7, 0.16),
          const Offset(0.5, 0.1),
        ],
      ], 40, 60));
      expect(cText.toUpperCase(), 'C');
      expect(oText.toUpperCase(), 'O');

      // Crossed '7'
      final sevenText = HandwritingRecognizer.recognizeStrokes(_glyphAt('7', [
        [const Offset(0.2, 0.12), const Offset(0.8, 0.12), const Offset(0.42, 0.9)],
        [const Offset(0.32, 0.52), const Offset(0.72, 0.52)],
      ], 40, 60));
      expect(sevenText, '7');

      // Lowercase 'i' with slightly separated dot stays on one line
      final lines = HandwritingRecognizer.segmentLines([
        _makeStroke('stem', const [Offset(60, 80), Offset(60, 130)]),
        _makeStroke('dot', const [Offset(60, 56), Offset(62, 58)]),
      ]);
      expect(lines, hasLength(1));
      expect(lines.single, hasLength(2));
    });

    test('naturally spaced words merge and startXOverride keeps styled words together', () {
      final w1 = _makeStroke('w1', const [Offset(0, 10), Offset(60, 50)]);
      // Gap = 74px with refH = 40px (1.85x) and slight vertical drift (y + 12)
      final w2 = _makeStroke('w2', const [Offset(134, 22), Offset(200, 62)]);
      final merged = OcrService.mergeLineSegments([
        RecognizedHandwritingLine(
          text: 'Hello',
          bounds: HandwritingRecognizer.boundsOfStrokes([w1]),
          strokes: [w1],
        ),
        RecognizedHandwritingLine(
          text: 'world',
          bounds: HandwritingRecognizer.boundsOfStrokes([w2]),
          strokes: [w2],
        ),
      ]);
      expect(merged, hasLength(1));
      expect(merged.single.text, 'Hello world');
      final labels = OcrService.mergeLineSegments([
        RecognizedHandwritingLine(
          text: 'Notes',
          bounds: HandwritingRecognizer.boundsOfStrokes([w1]),
          strokes: [w1],
        ),
        RecognizedHandwritingLine(
          text: 'စာအုပ်',
          bounds: HandwritingRecognizer.boundsOfStrokes([w2]),
          strokes: [w2],
        ),
      ]);
      expect(labels.map((l) => l.text), ['Notes', 'စာအုပ်']);

      int id = 0;
      final first = HandwritingBeautifier.synthesizeText(
        text: 'Hello',
        targetBounds: const Rect.fromLTWH(40, 100, 180, 40),
        style: HandwritingFormatStyle.neatPrint,
        colorValue: 0xFF1A1D24,
        baseWidth: 3.0,
        maxPageWidth: 794,
        nextId: () => 'a_${id++}',
      );
      final firstRight = first
          .map((s) => s.bounds.right)
          .reduce((a, b) => a > b ? a : b);
      final second = HandwritingBeautifier.synthesizeText(
        text: 'world',
        targetBounds: const Rect.fromLTWH(280, 100, 140, 40),
        style: HandwritingFormatStyle.neatPrint,
        colorValue: 0xFF1A1D24,
        baseWidth: 3.0,
        maxPageWidth: 794,
        nextId: () => 'b_${id++}',
        startXOverride: firstRight + 40 * 0.36,
      );
      final secondLeft = second
          .map((s) => s.bounds.left)
          .reduce((a, b) => a < b ? a : b);
      expect(secondLeft - firstRight, lessThan(30.0));
      expect(secondLeft - firstRight, greaterThan(5.0));
    });
  });
}
