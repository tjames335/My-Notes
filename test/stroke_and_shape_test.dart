import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/enums.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/services/shape_recognizer.dart';
import 'package:my_notes/utils/stroke_utils.dart';

void main() {
  test('converted Myanmar is erasable after save and move, typed text stays', () {
    const typed = TextElement(id:'t',x:10,y:10,width:100,height:40,text:'စာ');
    final box = TextElement.fromJson({
      ...typed.toJson(),
      'originalInk': [InkStroke(id:'i', tool:PenToolType.ballpoint,
          colorValue:0xff000000,width:2,points:const [StrokePoint(x:1,y:1)]).toJson()],
    });
    bool hit(TextElement t, List<Offset> path) =>
        StrokeUtils.erasesConvertedMyanmar(t,path,5);
    const tap = [Offset(40,30)];
    expect(hit(typed,tap),isFalse);
    expect(hit(box.copyWith(text:'Notes'),tap),isFalse);
    expect(hit(box,tap),isTrue);
    expect(hit(box.copyWith(x:150),tap),isFalse);
    expect(hit(box,const [Offset(0,30),Offset(150,30)]),isTrue);
    expect(hit(box,const [Offset(0,10),Offset(150,10)]),isFalse);
    expect(hit(box,const [Offset(12,12)]),isFalse);
    expect(hit(box,const [Offset(12,16)]),isTrue);
    expect(hit(box,const []),isFalse);
  });

  test('erasesConvertedText deletes converted English, Myanmar, and Auto text but protects typed text', () {
    const typedEn = TextElement(id: 't1', x: 10, y: 10, width: 100, height: 40, text: 'Notes');
    const typedMy = TextElement(id: 't2', x: 10, y: 10, width: 100, height: 40, text: 'စာ');
    final rawInk = [
      InkStroke(
        id: 'i',
        tool: PenToolType.ballpoint,
        colorValue: 0xff000000,
        width: 2,
        points: const [StrokePoint(x: 1, y: 1)],
      ),
    ];
    final autoEn = typedEn.copyWith(id: 'c1', originalInk: rawInk);
    final autoMy = typedMy.copyWith(id: 'c2', originalInk: rawInk);
    final autoMixed = typedEn.copyWith(id: 'c3', text: 'Notes မြန်မာ', originalInk: rawInk);
    final tinyConverted = TextElement(
      id: 'c4',
      x: 50,
      y: 50,
      width: 10,
      height: 10,
      text: 'i',
      originalInk: rawInk,
    );

    const tap = [Offset(40, 30)];
    // Typed text boxes stay protected from the eraser
    expect(StrokeUtils.erasesConvertedText(typedEn, tap, 5), isFalse);
    expect(StrokeUtils.erasesConvertedText(typedMy, tap, 5), isFalse);
    // Converted English, Myanmar, and mixed text are all erasable
    expect(StrokeUtils.erasesConvertedText(autoEn, tap, 5), isTrue);
    expect(StrokeUtils.erasesConvertedText(autoMy, tap, 5), isTrue);
    expect(StrokeUtils.erasesConvertedText(autoMixed, tap, 5), isTrue);
    // Tiny converted box falls back to un-deflated rect so it stays erasable
    expect(StrokeUtils.erasesConvertedText(tinyConverted, const [Offset(55, 55)], 2), isTrue);
    // Sweep across box erases it; empty path does not
    expect(StrokeUtils.erasesConvertedText(autoEn, const [Offset(0, 30), Offset(150, 30)], 5), isTrue);
    expect(StrokeUtils.erasesConvertedText(autoEn, const [], 5), isFalse);
  });

  group('ShapeRecognizer', () {
    RecognizedShapeResult recognize(List<(double, double)> xy) {
      return ShapeRecognizer.recognize(
        points: [for (final p in xy) StrokePoint(x: p.$1, y: p.$2)],
        tool: PenToolType.ballpoint, colorValue: 0xff000000,
        width: 3, opacity: 1, id: 'snap',
      );
    }

    test('small inverted triangle keeps its orientation across save and scale', () {
      final triangle = recognize([(10, 0), (40, 0), (20, 35), (0, 0), (10, 0)]).shape!;
      expect(triangle.kind, ShapeKind.triangle);
      final saved = ShapeElement.fromJson(triangle.toJson())
          .translate(30, 40).copyWith(x2: 120);
      expect(saved.corners, triangle.corners);
      expect(saved.corners.where((p) => p.dy < .1), hasLength(2));
      expect(saved.corners.singleWhere((p) => p.dy > .9).dx, closeTo(.5, .04));
    });

    test('rotated square stays rotated and does not become a circle', () {
      final box = recognize([(0, 50), (50, 0), (100, 50), (50, 100), (0, 50)]).shape!;
      expect(box.kind, ShapeKind.rectangle);
      expect(box.corners.where((p) => (p.dx - .5).abs() < .05), hasLength(2));
    });

    test('a small open U and a retraced scribble stay freehand', () {
      expect(recognize([(0, 0), (0, 30), (25, 30), (25, 0)]).matched, isFalse);
      expect(recognize([(0, 0), (70, 70), (0, 70), (70, 0), (0, 0)]).matched, isFalse);
    });

    test('imperfect box and oval are distinct', () {
      expect(recognize([(0, 1), (50, 0), (101, 3), (100, 49), (0, 50), (2, 3)]).shape?.kind,
          ShapeKind.rectangle);
      expect(recognize([(0, 25), (14, 7), (50, 0), (86, 7), (100, 25),
        (86, 43), (50, 50), (14, 43), (0, 25)]).shape?.kind, ShapeKind.ellipse);
    });
    test('recognizes straight line', () {
      final pts = List.generate(
        20,
        (i) => StrokePoint(x: 20.0 + i * 15.0, y: 100.0 + (i % 2) * 1.5),
      );
      final res = ShapeRecognizer.recognize(
        points: pts,
        tool: PenToolType.ballpoint,
        colorValue: 0xFF000000,
        width: 3.0,
        opacity: 1.0,
        id: 's1',
      );
      expect(res.matched, isTrue);
      expect(res.stroke, isNotNull);
      expect(res.stroke!.isStraightLine, isTrue);
      expect(res.stroke!.points.length, 2);
    });

    test('recognizes circle as ellipse shape', () {
      const cx = 200.0;
      const cy = 200.0;
      const r = 80.0;
      final pts = List.generate(40, (i) {
        final angle = (i / 39) * math.pi * 2;
        return StrokePoint(
          x: cx + r * math.cos(angle),
          y: cy + r * math.sin(angle),
        );
      });
      final res = ShapeRecognizer.recognize(
        points: pts,
        tool: PenToolType.fountain,
        colorValue: 0xFF000000,
        width: 3.0,
        opacity: 1.0,
        id: 's2',
      );
      expect(res.matched, isTrue);
      expect(res.shape?.kind, ShapeKind.ellipse);
    });

    test('recognizes rectangle shape', () {
      final pts = <StrokePoint>[
        for (int i = 0; i <= 10; i++) StrokePoint(x: 50 + i * 20.0, y: 50),
        for (int i = 1; i <= 10; i++) StrokePoint(x: 250, y: 50 + i * 15.0),
        for (int i = 1; i <= 10; i++) StrokePoint(x: 250 - i * 20.0, y: 200),
        for (int i = 1; i <= 10; i++) StrokePoint(x: 50, y: 200 - i * 15.0),
      ];
      final res = ShapeRecognizer.recognize(
        points: pts,
        tool: PenToolType.ballpoint,
        colorValue: 0xFF000000,
        width: 3.0,
        opacity: 1.0,
        id: 's3',
      );
      expect(res.matched, isTrue);
      expect(res.shape?.kind, ShapeKind.rectangle);
    });

    test('recognizes triangle shape', () {
      final pts = <StrokePoint>[
        for (int i = 0; i <= 10; i++)
          StrokePoint(x: 150 - i * 8.0, y: 40 + i * 14.0),
        for (int i = 1; i <= 10; i++)
          StrokePoint(x: 70 + i * 16.0, y: 180),
        for (int i = 1; i <= 10; i++)
          StrokePoint(x: 230 - i * 8.0, y: 180 - i * 14.0),
      ];
      final res = ShapeRecognizer.recognize(
        points: pts,
        tool: PenToolType.ballpoint,
        colorValue: 0xFF000000,
        width: 3.0,
        opacity: 1.0,
        id: 's4',
      );
      expect(res.matched, isTrue);
      expect(res.shape?.kind, ShapeKind.triangle);
    });

    test('does not snap handwriting squiggle', () {
      final pts = List.generate(
        24,
        (i) => StrokePoint(
          x: 20 + i * 10.0,
          y: 120 + math.sin(i * 1.4) * 38.0,
        ),
      );
      final res = ShapeRecognizer.recognize(
        points: pts,
        tool: PenToolType.fountain,
        colorValue: 0xFF000000,
        width: 3.0,
        opacity: 1.0,
        id: 's5',
      );
      expect(res.matched, isFalse);
    });
  });

  group('StrokeUtils', () {
    test('partial eraser splits a long stroke cleanly into two strokes', () {
      final stroke = InkStroke(
        id: 'orig',
        tool: PenToolType.ballpoint,
        colorValue: 0xFF000000,
        width: 3.0,
        points: const [
          StrokePoint(x: 0, y: 100),
          StrokePoint(x: 300, y: 100),
        ],
      );
      int counter = 0;
      final split = StrokeUtils.erasePartialFromStroke(
        stroke: stroke,
        eraserPoints: const [Offset(150, 95), Offset(150, 105)],
        eraserRadius: 20.0,
        nextId: () => 'sub_${counter++}',
      );
      expect(split.length, 2);
      expect(split.first.points.last.x, lessThan(135));
      expect(split.last.points.first.x, greaterThan(165));
    });

    test('lasso selection identifies strokes inside polygon', () {
      final inside = InkStroke(
        id: 'in',
        tool: PenToolType.ballpoint,
        colorValue: 0xFF000000,
        width: 3.0,
        points: const [
          StrokePoint(x: 60, y: 60),
          StrokePoint(x: 90, y: 90),
        ],
      );
      final outside = InkStroke(
        id: 'out',
        tool: PenToolType.ballpoint,
        colorValue: 0xFF000000,
        width: 3.0,
        points: const [
          StrokePoint(x: 300, y: 300),
          StrokePoint(x: 340, y: 340),
        ],
      );
      const poly = [
        Offset(20, 20),
        Offset(150, 20),
        Offset(150, 150),
        Offset(20, 150),
      ];
      expect(StrokeUtils.isStrokeInsideLasso(inside, poly), isTrue);
      expect(StrokeUtils.isStrokeInsideLasso(outside, poly), isFalse);
    });
  });
}
