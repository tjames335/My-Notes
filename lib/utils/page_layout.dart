import 'dart:math' as math;
import '../models/note_page.dart';

/// Geometry depends on page order and dimensions, never the number of strokes.
class PageLayout {
  double worldWidth = 0, worldHeight = 0;
  final _tops = <double>[];

  void update(
    List<NotePage> pages,
    double widthHint,
    double padding,
    double gap,
  ) {
    _tops.clear();
    var y = padding;
    var width = widthHint;
    for (final page in pages) {
      _tops.add(y);
      y += page.height + gap;
      width = math.max(width, page.width);
    }
    worldWidth = width + 2 * padding;
    worldHeight = y + 140;
  }

  int closest(double y, double gap) {
    var low = 0, high = _tops.length - 1;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (y > _tops[mid + 1] - gap / 2) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  int get length => _tops.length;
  double top(int i) => _tops[i];
}
