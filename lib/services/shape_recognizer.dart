import 'dart:math' as math;
import 'dart:ui';

import '../models/enums.dart';
import '../models/ink_models.dart';
import '../utils/stroke_utils.dart';

class RecognizedShapeResult {
  const RecognizedShapeResult({
    this.stroke,
    this.shape,
  });

  final InkStroke? stroke;
  final ShapeElement? shape;

  bool get matched => stroke != null || shape != null;
}

/// Geometric "Hold-to-Snap" recognizer for My Notes smart shapes:
/// straight lines, circles/ellipses, rectangles, and triangles.
class ShapeRecognizer {
  ShapeRecognizer._();

  static RecognizedShapeResult recognize({
    required List<StrokePoint> points,
    required PenToolType tool,
    required int colorValue,
    required double width,
    required double opacity,
    required String id,
  }) {
    if (points.length < 3) return const RecognizedShapeResult();

    final offsets = points.map((p) => p.offset).toList();
    final first = offsets.first;
    final last = offsets.last;
    final bounds = _boundingBox(offsets);
    final diag = _hypot(bounds.width, bounds.height);
    if (diag < 24.0) return const RecognizedShapeResult();

    final pathLen = _pathLength(offsets);
    final chordLen = (last - first).distance;

    // 1. Check straight line (including highlighter straight-line snap).
    if (chordLen > diag * 0.72 && pathLen < chordLen * 1.18) {
      double maxDev = 0.0;
      for (final p in offsets) {
        final d = StrokeUtils.distancePointToSegment(p, first, last);
        if (d > maxDev) maxDev = d;
      }
      if (maxDev <= math.max(12.0, chordLen * 0.07)) {
        return RecognizedShapeResult(
          stroke: InkStroke(
            id: id,
            tool: tool,
            colorValue: colorValue,
            width: width,
            opacity: opacity,
            isStraightLine: true,
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
            points: [
              StrokePoint(x: first.dx, y: first.dy, pressure: 0.55),
              StrokePoint(x: last.dx, y: last.dy, pressure: 0.55),
            ],
          ),
        );
      }
    }

    // Closed outlines need a meaningful area and a nearly complete single lap.
    const miss = RecognizedShapeResult();
    final short = bounds.shortestSide;
    if (points.length < 4 || short < 9 || chordLen > diag * 0.23 ||
        pathLen < 1.75 * diag || pathLen > 3.55 * diag) {
      return miss;
    }

    RecognizedShapeResult polygon(ShapeKind kind, List<Offset> vertices) {
      final box = _boundingBox(vertices);
      return RecognizedShapeResult(
        shape: ShapeElement(
          id: id,
          kind: kind,
          x1: box.left, y1: box.top, x2: box.right, y2: box.bottom,
          corners: [
            for (final p in vertices)
              Offset((p.dx - box.left) / box.width, (p.dy - box.top) / box.height),
          ],
          strokeColorValue: colorValue, strokeWidth: width,
        ),
      );
    }

    // Sampling by distance prevents a pause at one corner biasing the fit.
    final samples = _sampleLoop([...offsets, first], pathLen + chordLen);
    final corners = _loopCorners(samples, math.min(diag * .045, short * .12));
    if (corners.length == 3 || corners.length == 4) {
      final edges = [
        for (var i = 0; i < corners.length; i++)
          corners[(i + 1) % corners.length] - corners[i],
      ];
      if (edges.every((e) => e.distance > diag * .12)) {
        if (corners.length == 3) {
          final twiceArea = (edges[0].dx * edges[1].dy -
              edges[0].dy * edges[1].dx).abs();
          if (twiceArea > .10 * diag * diag) {
            return polygon(ShapeKind.triangle, corners);
          }
        } else {
          // Fit perpendicular axes to opposite edges, including tilted boxes.
          final u = (edges[0] - edges[2]) / 4;
          final v = (edges[1] - edges[3]) / 4;
          if (u.distance > 0 && v.distance > 0 &&
              _dot(u, v).abs() < .30 * u.distance * v.distance &&
              (edges[0] + edges[2]).distance < short * .40 &&
              (edges[1] + edges[3]).distance < short * .40) {
            final center = corners.reduce((a, b) => a + b) / 4;
            final long = u.distance >= v.distance ? u : v;
            var axis = long / long.distance;
            if (axis.dy.abs() < .07) axis = Offset(axis.dx.sign, 0);
            if (axis.dx.abs() < .07) axis = Offset(0, axis.dy.sign);
            final normal = Offset(-axis.dy, axis.dx);
            final x = axis * long.distance;
            final y = normal * (u.distance >= v.distance ? v.distance : u.distance);
            return polygon(ShapeKind.rectangle, [
              center - x - y, center + x - y, center + x + y, center - x + y,
            ]);
          }
        }
      }
    }

    // Require coverage around the ellipse, not just points near its edge.
    final sectors = <int>{};
    double error = 0;
    for (final p in samples) {
      final x = (p.dx - bounds.center.dx) * 2 / bounds.width;
      final y = (p.dy - bounds.center.dy) * 2 / bounds.height;
      final deviation = (_hypot(x, y) - 1).abs();
      if (deviation > .32) return miss;
      error += deviation;
      sectors.add(((math.atan2(y, x) / math.pi + 1) * 6).floor() % 12);
    }
    if (error / samples.length > .12 || sectors.length < 11) return miss;
    return RecognizedShapeResult(
      shape: ShapeElement(
        id: id, kind: ShapeKind.ellipse,
        x1: bounds.left, y1: bounds.top, x2: bounds.right, y2: bounds.bottom,
        strokeColorValue: colorValue, strokeWidth: width,
      ),
    );
  }

  static double _dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;

  static List<Offset> _sampleLoop(List<Offset> loop, double length) {
    const count = 96;
    final samples = <Offset>[];
    var distance = 0.0;
    for (int i = 1; i < loop.length; i++) {
      final delta = loop[i] - loop[i - 1];
      final step = delta.distance;
      if (step == 0) continue;
      while (samples.length < count &&
          samples.length * length / count < distance + step) {
        final t = (samples.length * length / count - distance) / step;
        samples.add(loop[i - 1] + delta * t);
      }
      distance += step;
    }
    return samples;
  }

  static List<Offset> _loopCorners(List<Offset> loop, double tolerance) {
    // Split at opposite extremes so starting midway along a side is valid.
    int farthest(int from) {
      var best = from;
      for (int i = 0; i < loop.length; i++) {
        if ((loop[i] - loop[from]).distanceSquared >
            (loop[best] - loop[from]).distanceSquared) {
          best = i;
        }
      }
      return best;
    }
    final a = farthest(0);
    final b = farthest(a);
    final lo = math.min(a, b);
    final hi = math.max(a, b);
    final left = _rdpSimplify(loop.sublist(lo, hi + 1), tolerance);
    final right = _rdpSimplify(
      [...loop.skip(hi), ...loop.take(lo + 1)], tolerance,
    );
    return [...left.take(left.length - 1), ...right.take(right.length - 1)];
  }

  static double _hypot(double a, double b) => math.sqrt(a * a + b * b);

  static Rect _boundingBox(List<Offset> pts) {
    double minX = pts.first.dx;
    double maxX = pts.first.dx;
    double minY = pts.first.dy;
    double maxY = pts.first.dy;
    for (final p in pts) {
      if (p.dx < minX) minX = p.dx;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  static double _pathLength(List<Offset> pts) {
    double total = 0.0;
    for (int i = 1; i < pts.length; i++) {
      total += (pts[i] - pts[i - 1]).distance;
    }
    return total;
  }

  static List<Offset> _rdpSimplify(List<Offset> pts, double epsilon) {
    if (pts.length < 3) return List<Offset>.from(pts);
    double maxDist = 0.0;
    int index = 0;
    for (int i = 1; i < pts.length - 1; i++) {
      final d = StrokeUtils.distancePointToSegment(pts[i], pts.first, pts.last);
      if (d > maxDist) {
        maxDist = d;
        index = i;
      }
    }
    if (maxDist > epsilon) {
      final left = _rdpSimplify(pts.sublist(0, index + 1), epsilon);
      final right = _rdpSimplify(pts.sublist(index), epsilon);
      return [...left.sublist(0, left.length - 1), ...right];
    }
    return [pts.first, pts.last];
  }
}
