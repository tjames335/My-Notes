import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/enums.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/models/note_page.dart';
import 'package:my_notes/services/storage_service.dart';
import 'package:my_notes/widgets/editor/page_elements_layer.dart';

void main() {
  Widget buildLayer({
    required NotePage page,
    required PenToolType activeTool,
    bool studyMode = false,
    String? selectedElementId,
    ValueChanged<String?>? onSelectElement,
    void Function(InkConversion entry, Offset delta)? onMoveConversion,
    ValueChanged<InkConversion>? onRestoreConversion,
    ValueChanged<InkConversion>? onCorrectCase,
    ValueChanged<TextElement>? onTextChanged,
    ValueChanged<InkConversion>? onDeleteConversion,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: page.width,
          height: page.height,
          child: PageElementsLayer(
            notebookId: 'test-nb',
            page: page,
            storage: StorageService(),
            activeTool: activeTool,
            studyMode: studyMode,
            selectedElementId: selectedElementId,
            selectedLassoTapeIds: const {},
            selectedLassoTextIds: const {},
            selectedLassoStickyIds: const {},
            selectedLassoImageIds: const {},
            lassoDelta: Offset.zero,
            onSelectElement: onSelectElement ?? (_) {},
            onUpdateTextBox: (box, {recordUndo = true}) => onTextChanged?.call(box),
            onDeleteTextBox: (_) {},
            onMoveConversion: onMoveConversion,
            onRestoreConversion: onRestoreConversion,
            onCorrectCase: onCorrectCase,
            onDeleteConversion: onDeleteConversion,
            onUpdateStickyNote: (_, {recordUndo = true}) {},
            onDeleteStickyNote: (_) {},
            onUpdateImage: (_, {recordUndo = true}) {},
            onDeleteImage: (_) {},
            onUpdateTape: (_, {recordUndo = true}) {},
            onDeleteTape: (_) {},
            onToggleTapeReveal: (_) {},
            onEditBegin: () {},
          ),
        ),
      ),
    );
  }

  group('Active Recall Tape visibility', () {
    testWidgets('hidden tape is 100% opaque outside and inside study mode', (
      tester,
    ) async {
      final page = NotePage(
        id: 'p1',
        tapes: const [
          RecallTapeElement(
            id: 'tape-1',
            x: 100,
            y: 120,
            width: 160,
            height: 40,
            colorValue: 0xAA6366F1,
            revealed: false,
          ),
        ],
      );

      for (final studyMode in [false, true]) {
        await tester.pumpWidget(
          buildLayer(
            page: page,
            activeTool: PenToolType.pan,
            studyMode: studyMode,
          ),
        );
        final opacity = tester.widget<AnimatedOpacity>(
          find.byType(AnimatedOpacity),
        );
        expect(opacity.opacity, 1.0);

        final container = tester.widget<Container>(
          find.descendant(
            of: find.byType(AnimatedOpacity),
            matching: find.byType(Container),
          ),
        );
        final deco = container.decoration as BoxDecoration;
        expect(deco.color?.a, 1.0);
      }
    });

    testWidgets('revealed tape fades to 0.16 outside and inside study mode', (
      tester,
    ) async {
      final page = NotePage(
        id: 'p1',
        tapes: const [
          RecallTapeElement(
            id: 'tape-1',
            x: 100,
            y: 120,
            width: 160,
            height: 40,
            colorValue: 0xFF6366F1,
            revealed: true,
          ),
        ],
      );

      for (final studyMode in [false, true]) {
        await tester.pumpWidget(
          buildLayer(
            page: page,
            activeTool: PenToolType.pan,
            studyMode: studyMode,
          ),
        );
        final opacity = tester.widget<AnimatedOpacity>(
          find.byType(AnimatedOpacity),
        );
        expect(opacity.opacity, 0.16);
      }
    });
  });

  group('Hand tool on transformed text (InkConversion)', () {
    final styledStroke = InkStroke(
      id: 'styled-1',
      tool: PenToolType.ballpoint,
      colorValue: 0xFF000000,
      width: 3,
      points: const [
        StrokePoint(x: 100, y: 100),
        StrokePoint(x: 200, y: 140),
      ],
    );
    final rawStroke = InkStroke(
      id: 'raw-1',
      tool: PenToolType.ballpoint,
      colorValue: 0xFF000000,
      width: 3,
      points: const [
        StrokePoint(x: 100, y: 100),
        StrokePoint(x: 180, y: 135),
      ],
    );
    final conversion = InkConversion(
      'Hello',
      {'styled-1'},
      [rawStroke],
      styledStroke.points.first,
    );

    testWidgets('selects and moves transformed ink conversion with hand tool', (
      tester,
    ) async {
      String? selectedId;
      Offset? movedDelta;
      final page = NotePage(
        id: 'p1',
        strokes: [styledStroke],
        conversions: [conversion],
      );

      await tester.pumpWidget(
        buildLayer(
          page: page,
          activeTool: PenToolType.pan,
          onSelectElement: (id) => selectedId = id,
          onMoveConversion: (_, d) => movedDelta = d,
        ),
      );

      await tester.tapAt(const Offset(150, 120));
      expect(selectedId, conversion.selectionId);

      await tester.dragFrom(const Offset(150, 120), const Offset(40, 25));
      expect(movedDelta, isNotNull);
      expect(movedDelta!.dx, greaterThan(0));
      expect(movedDelta!.dy, greaterThan(0));
    });

    testWidgets('shows restore and delete controls when conversion is selected', (
      tester,
    ) async {
      bool restored = false;
      bool deleted = false;
      final page = NotePage(
        id: 'p1',
        strokes: [styledStroke],
        conversions: [conversion],
      );

      await tester.pumpWidget(
        buildLayer(
          page: page,
          activeTool: PenToolType.pan,
          selectedElementId: conversion.selectionId,
          onRestoreConversion: (_) => restored = true,
          onDeleteConversion: (_) => deleted = true,
        ),
      );

      await tester.tap(find.byTooltip('Restore original ink'));
      expect(restored, isTrue);

      await tester.tap(find.byTooltip('Delete transformed text'));
      expect(deleted, isTrue);
    });

    testWidgets('correct capitalization on a saved Auto text box', (tester) async {
      final box = TextElement.fromJson(TextElement(
        id: 'auto', x: 50, y: 120, text: 'ab 123!', bold: true,
        originalInk: [rawStroke],
      ).toJson());
      TextElement? result;
      Future<void> select(TextElement item) => tester.pumpWidget(buildLayer(
        page: NotePage(id: 'p', textBoxes: [item]),
        activeTool: PenToolType.pan,
        selectedElementId: item.id,
        onTextChanged: (value) => result = value,
      ));

      final button = find.byTooltip('Correct capitalization');
      await select(box.copyWith(originalInk: []));
      expect(button, findsNothing);
      await select(box.copyWith(text: '123'));
      expect(button, findsNothing);
      await select(box);
      for (final action in ['Cancel', 'Apply']) {
        await tester.tap(button);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(OutlinedButton, 'b'));
        await tester.pumpAndSettle();
        expect(find.text('aB 123!'), findsOneWidget);
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        if (action == 'Cancel') expect(result, isNull);
      }
      expect(result!.toJson(), box.copyWith(text: 'aB 123!').toJson());
    });

    testWidgets('saved case-sensitive conversions expose correction through the hand tool', (tester) async {
      final saved = InkConversion.fromJson({
        ...conversion.toJson(),
        'caseStyle': 'cleanCursive',
      });
      InkConversion? selected;
      await tester.pumpWidget(buildLayer(
        page: NotePage(id: 'p', strokes: [styledStroke], conversions: [saved]),
        activeTool: PenToolType.pan,
        selectedElementId: saved.selectionId,
        onCorrectCase: (entry) => selected = entry,
      ));
      await tester.tap(find.byTooltip('Correct capitalization'));
      expect(selected?.caseStyle, 'cleanCursive');
      expect(selected?.source.single.id, rawStroke.id);
      expect(InkConversion.fromJson(conversion.toJson()).caseStyle, isNull);
    });

    test('moving converted strokes preserves restoreConversion offset', () {
      final page = NotePage(
        id: 'p1',
        strokes: [styledStroke],
        conversions: [conversion],
        ocrText: 'Hello',
      );
      final moved = page.copyWith(
        strokes: [styledStroke.translate(50, 30)],
      );
      final restored = moved.restoreConversion(moved.conversions.single);
      expect(restored.conversions, isEmpty);
      expect(restored.strokes.single.points.first.x, 150);
      expect(restored.strokes.single.points.first.y, 130);
      expect(restored.ocrText, isEmpty);
    });
  });
}
