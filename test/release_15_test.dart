import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/app_settings.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/models/note_page.dart';
import 'package:my_notes/models/study_models.dart';
import 'package:my_notes/screens/editor_screen.dart';
import 'package:my_notes/services/ocr_service.dart';
import 'package:my_notes/services/pdf_service.dart';
import 'package:my_notes/services/storage_service.dart';
import 'package:my_notes/widgets/ink_canvas_painter.dart';

class _MemoryStorage extends StorageService {
  final saves = <Notebook>[];

  @override
  Future<void> saveNotebook(Notebook notebook) async => saves.add(notebook);
}

void main() {
  test('laser and lasso repaint when a shared buffer grows', () {
    final trail = <StrokePoint>[];
    final polygon = <Offset>[];
    InkCanvasPainter painter() => InkCanvasPainter(
      strokes: const [],
      shapes: const [],
      laserPoints: trail,
      lassoPolygon: polygon,
    );
    final before = painter();
    expect(painter().shouldRepaint(before), isFalse);
    trail.add(const StrokePoint(x: 1, y: 1));
    expect(painter().shouldRepaint(before), isTrue);
    trail.clear();
    polygon.addAll([Offset.zero, const Offset(10, 20)]);
    expect(painter().shouldRepaint(before), isTrue);
  });

  testWidgets('continuous edits save frozen strokes before an idle gap', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final storage = _MemoryStorage();
    final book = Notebook(
      id: 'book',
      title: 'Pen',
      createdAtMs: 1,
      updatedAtMs: 1,
      pages: [NotePage(id: 'one')],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: EditorScreen(
          notebook: book,
          allNotebooks: [book],
          settings: AppSettings(),
          storage: storage,
          pdfService: PdfService(storage),
          ocrService: OcrService(storage),
          onSettingsChanged: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    storage.saves.clear();
    for (var i = 0; i < 14; i++) {
      final pen = await tester.startGesture(
        const Offset(480, 360),
        kind: PointerDeviceKind.stylus,
      );
      for (var j = 1; j <= 20; j++) {
        await pen.moveTo(Offset(480.0 + j, 360.0 + i));
      }
      await tester.pump();
      await pen.up();
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(storage.saves, hasLength(1));
    final snapshot = storage.saves.first.pages.single.strokes;
    expect(snapshot, hasLength(13));
    expect(snapshot.first.points, hasLength(21));
    expect(snapshot.first.points.clear, throwsUnsupportedError);
    await tester.pump(const Duration(milliseconds: 50));
    expect(storage.saves, hasLength(2));
    expect(storage.saves.last.pages.single.strokes, hasLength(14));
    expect(snapshot, hasLength(13));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
