import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/services/handwriting_recognizer.dart';
import 'package:my_notes/services/ocr_service.dart';
import '../tool/ink_sample.dart';

void main() {
  test('Both orders include touching and spaced samples', () {
    final bounds = HandwritingRecognizer.boundsOfStrokes;
    expect(samples(), hasLength(7));
    for (final sample in samples().skip(3)) {
      final n = sample.name.startsWith('my') ? 6 : 4;
      final a = bounds(sample.ink.take(n).toList());
      final b = bounds(sample.ink.skip(n).toList());
      expect(
        b.left - a.right,
        closeTo(sample.name.endsWith(' 0') ? 0 : 80, 0.01),
      );
      expect(b.center.dy, closeTo(a.center.dy, 0.01));
      expect(sample.ink.map((s) => s.id).toSet(), hasLength(10));
    }
  });
  test(
    'Scoring checks source strokes and separates review from replacement',
    () {
      final sample = samples().elementAt(2);
      RecognizedHandwritingLine line(
        int index,
        String text, [
        bool review = false,
      ]) {
        final ink = samples().elementAt(index).ink;
        return RecognizedHandwritingLine(
          text: text,
          strokes: ink,
          bounds: HandwritingRecognizer.boundsOfStrokes(ink),
          options: review ? [text] : [],
        );
      }

      final en = line(0, 'I am');
      final my = line(1, 'မောင်မောင်');
      expect(report(sample, 'en', [en]), startsWith('MATCH'));
      expect(report(sample, 'my', [my]), startsWith('MATCH'));
      expect(report(sample, 'auto', [en, my]), startsWith('MATCH'));
      expect(report(sample, 'en', [line(1, 'I am')]), startsWith('CHECK'));
      expect(
        report(sample, 'auto', [en, line(1, 'မောင်မောင်', true)]),
        allOf(startsWith('CHECK'), contains('Review 1')),
      );
    },
  );
}
