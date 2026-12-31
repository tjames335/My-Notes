import 'dart:math' as math;
import 'dart:ui';

import '../models/enums.dart';
import '../models/ink_models.dart';

class StrokeUtils {
  StrokeUtils._();

  static double distancePointToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lenSq <= 1e-6) return (p - a).distance;
    final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lenSq).clamp(
      0.0,
      1.0,
    );
    final proj = Offset(a.dx + ab.dx * t, a.dy + ab.dy * t);
    return (p - proj).distance;
  }

  static double distanceSegmentToSegment(
    Offset a1,
    Offset a2,
    Offset b1,
    Offset b2,
  ) {
    if (_segmentsIntersect(a1, a2, b1, b2)) return 0.0;
    return math.min(
      math.min(
        distancePointToSegment(a1, b1, b2),
        distancePointToSegment(a2, b1, b2),
      ),
      math.min(
        distancePointToSegment(b1, a1, a2),
        distancePointToSegment(b2, a1, a2),
      ),
    );
  }

  static bool _segmentsIntersect(Offset p1, Offset p2, Offset p3, Offset p4) {
    double cross(Offset a, Offset b, Offset c) =>
        (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);
    final d1 = cross(p3, p4, p1);
    final d2 = cross(p3, p4, p2);
    final d3 = cross(p1, p2, p3);
    final d4 = cross(p1, p2, p4);
    if (((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
        ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))) {
      return true;
    }
    return false;
  }

  static bool strokeIntersectsEraser(
    InkStroke stroke,
    List<Offset> eraserPoints,
    double eraserRadius,
  ) {
    if (stroke.points.isEmpty || eraserPoints.isEmpty) return false;
    final erRect = _boundsOfOffsets(eraserPoints, eraserRadius + stroke.width);
    if (!stroke.bounds.overlaps(erRect)) return false;

    final threshold = eraserRadius + stroke.width * 0.45;
    if (stroke.points.length == 1) {
      final pt = stroke.points.first.offset;
      for (int j = 0; j < eraserPoints.length; j++) {
        if (j == 0 && (pt - eraserPoints[0]).distance <= threshold) return true;
        if (j > 0 &&
            distancePointToSegment(pt, eraserPoints[j - 1], eraserPoints[j]) <=
                threshold) {
          return true;
        }
      }
      return false;
    }

    for (int i = 1; i < stroke.points.length; i++) {
      final a1 = stroke.points[i - 1].offset;
      final a2 = stroke.points[i].offset;
      for (int j = 0; j < eraserPoints.length; j++) {
        if (j == 0) {
          if (distancePointToSegment(eraserPoints[0], a1, a2) <= threshold) {
            return true;
          }
        } else {
          if (distanceSegmentToSegment(
                a1,
                a2,
                eraserPoints[j - 1],
                eraserPoints[j],
              ) <=
              threshold) {
            return true;
          }
        }
      }
    }
    return false;
  }

  static bool _erasesTextBox(
    TextElement box,
    List<Offset> path,
    double radius,
  ) {
    final deflated = box.rect.deflate(6);
    final rect = deflated.isEmpty ? box.rect : deflated;
    if (rect.isEmpty) return false;
    final end = path.last;
    final start = path.length > 1 ? path[path.length - 2] : end;
    if (rect.contains(start) || rect.contains(end)) return true;
    if (!Rect.fromPoints(start, end).inflate(radius + .01).overlaps(rect)) {
      return false;
    }
    bool touches(Offset a, Offset b) =>
        distanceSegmentToSegment(start, end, a, b) <= radius;
    return touches(rect.topLeft, rect.topRight) ||
        touches(rect.topRight, rect.bottomRight) ||
        touches(rect.bottomRight, rect.bottomLeft) ||
        touches(rect.bottomLeft, rect.topLeft);
  }

  /// Returns true when [path] with [radius] erases any transformed text box
  /// (English, Myanmar, or mixed Auto), while keeping typed text protected.
  static bool erasesConvertedText(
    TextElement box,
    List<Offset> path,
    double radius,
  ) {
    if (path.isEmpty || !box.isConvertedText) return false;
    return _erasesTextBox(box, path, radius);
  }

  // A shaped text run has no separable ink strokes. Test the most recent
  // sweep against the text area, excluding the editor's six-pixel padding.
  static bool erasesConvertedMyanmar(
    TextElement box,
    List<Offset> path,
    double radius,
  ) {
    if (path.isEmpty || !box.isConvertedMyanmar) return false;
    return _erasesTextBox(box, path, radius);
  }

  static bool shapeIntersectsEraser(
    ShapeElement shape,
    List<Offset> eraserPoints,
    double eraserRadius,
  ) {
    if (eraserPoints.isEmpty) return false;
    final r = shape.bounds;
    final tolerance = eraserRadius + shape.strokeWidth / 2;
    final reach = math.max(12.0, shape.strokeWidth * 3.8);
    if (!_boundsOfOffsets(
      eraserPoints,
      tolerance + reach,
    ).overlaps(r.inflate(.01))) {
      return false;
    }
    bool hits(Offset a, Offset b) {
      if (distancePointToSegment(eraserPoints.first, a, b) <= tolerance) {
        return true;
      }
      for (var i = 1; i < eraserPoints.length; i++) {
        if (distanceSegmentToSegment(
              a,
              b,
              eraserPoints[i - 1],
              eraserPoints[i],
            ) <=
            tolerance) {
          return true;
        }
      }
      return false;
    }

    if (shape.kind == ShapeKind.line ||
        shape.kind == ShapeKind.arrow ||
        shape.kind == ShapeKind.axes) {
      return lineSegments(shape).any((edge) => hits(edge.$1, edge.$2));
    }
    if ((shape.fillColorValue ?? 0) >>> 24 != 0 &&
        shapeOutline(shape).contains(eraserPoints.first)) {
      return true;
    }
    // Sample curved edges at sub-pixel chord error. Straight edges use
    // their exact vertices, including rotated and snapped polygons.
    if (shape.kind == ShapeKind.ellipse && shape.corners.length < 3) {
      final count = math.max(
        32,
        (math.pi * math.sqrt(r.longestSide * 2)).ceil(),
      );
      Offset at(int i) {
        final angle = i * 2 * math.pi / count;
        return r.center +
            Offset(
              r.width * .5 * math.cos(angle),
              r.height * .5 * math.sin(angle),
            );
      }

      var prev = at(0);
      for (var i = 1; i <= count; i++) {
        final next = at(i);
        if (hits(prev, next)) return true;
        prev = next;
      }
      return false;
    }
    final vertices = polygonVertices(shape);
    for (var i = 0; i < vertices.length; i++) {
      if (hits(vertices[i], vertices[(i + 1) % vertices.length])) return true;
    }
    return false;
  }

  static List<Offset> polygonVertices(ShapeElement shape) {
    final r = shape.bounds;
    if (shape.corners.length >= 3) {
      return [
        for (final p in shape.corners)
          Offset(r.left + r.width * p.dx, r.top + r.height * p.dy),
      ];
    }
    if (shape.kind == ShapeKind.triangle) {
      return [r.topCenter, r.bottomRight, r.bottomLeft];
    }
    return [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft];
  }

  static Path shapeOutline(ShapeElement shape) {
    if (shape.kind == ShapeKind.ellipse && shape.corners.length < 3) {
      return Path()..addOval(shape.bounds);
    }
    return Path()..addPolygon(polygonVertices(shape), true);
  }

  static Iterable<(Offset, Offset)> lineSegments(ShapeElement shape) sync* {
    Iterable<(Offset, Offset)> arrow(Offset start, Offset end) sync* {
      yield (start, end);
      final angle = (end - start).direction;
      final length = math.max(12.0, shape.strokeWidth * 3.8);
      for (final delta in [-.48, .48]) {
        yield (end, end - Offset.fromDirection(angle + delta, length));
      }
    }

    if (shape.kind != ShapeKind.axes) {
      final a = Offset(shape.x1, shape.y1), b = Offset(shape.x2, shape.y2);
      if (shape.kind == ShapeKind.line) {
        yield (a, b);
      } else {
        yield* arrow(a, b);
      }
      return;
    }
    final r = shape.bounds;
    yield* arrow(r.centerLeft, r.centerRight);
    yield* arrow(r.bottomCenter, r.topCenter);
    final half = math.max(3.5, shape.strokeWidth * 1.4);
    for (final sign in [-1, 1]) {
      for (var d = 28.0; d < r.width * .45; d += 28) {
        yield (
          r.center + Offset(sign * d, -half),
          r.center + Offset(sign * d, half),
        );
      }
      for (var d = 28.0; d < r.height * .45; d += 28) {
        yield (
          r.center + Offset(-half, sign * d),
          r.center + Offset(half, sign * d),
        );
      }
    }
  }

  /// Splits an [InkStroke] into 0, 1, or more remaining strokes by removing
  /// segments touched by [eraserPoints] within [eraserRadius].
  static List<InkStroke> erasePartialFromStroke({
    required InkStroke stroke,
    required List<Offset> eraserPoints,
    required double eraserRadius,
    required String Function() nextId,
  }) {
    if (!strokeIntersectsEraser(stroke, eraserPoints, eraserRadius)) {
      return [stroke];
    }
    if (stroke.points.length <= 1) {
      return const [];
    }

    // Densify stroke points along long segments so precision erasing is clean.
    final dense = <StrokePoint>[stroke.points.first];
    final maxStep = math.max(4.0, eraserRadius * 0.45);
    for (int i = 1; i < stroke.points.length; i++) {
      final prev = stroke.points[i - 1];
      final curr = stroke.points[i];
      final dist = (curr.offset - prev.offset).distance;
      if (dist > maxStep) {
        final steps = (dist / maxStep).ceil();
        for (int s = 1; s < steps; s++) {
          final t = s / steps;
          dense.add(
            StrokePoint(
              x: prev.x + (curr.x - prev.x) * t,
              y: prev.y + (curr.y - prev.y) * t,
              pressure: prev.pressure + (curr.pressure - prev.pressure) * t,
              timestampMs:
                  (prev.timestampMs + (curr.timestampMs - prev.timestampMs) * t)
                      .round(),
            ),
          );
        }
      }
      dense.add(curr);
    }

    final threshold = eraserRadius + stroke.width * 0.45;
    bool isErased(Offset p) {
      for (int j = 0; j < eraserPoints.length; j++) {
        if (j == 0) {
          if ((p - eraserPoints[0]).distance <= threshold) return true;
        } else {
          if (distancePointToSegment(p, eraserPoints[j - 1], eraserPoints[j]) <=
              threshold) {
            return true;
          }
        }
      }
      return false;
    }

    final result = <InkStroke>[];
    var currentChunk = <StrokePoint>[];
    for (final pt in dense) {
      if (isErased(pt.offset)) {
        if (currentChunk.length >= 2) {
          result.add(stroke.copyWith(id: nextId(), points: currentChunk));
        }
        currentChunk = <StrokePoint>[];
      } else {
        currentChunk.add(pt);
      }
    }
    if (currentChunk.length >= 2) {
      result.add(stroke.copyWith(id: nextId(), points: currentChunk));
    }
    return result;
  }

  static bool isPointInPolygon(Offset p, List<Offset> polygon) {
    if (polygon.length < 3) return false;
    bool inside = false;
    for (int i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final xi = polygon[i].dx;
      final yi = polygon[i].dy;
      final xj = polygon[j].dx;
      final yj = polygon[j].dy;
      final intersect =
          ((yi > p.dy) != (yj > p.dy)) &&
          (p.dx <
              (xj - xi) * (p.dy - yi) / ((yj - yi) == 0 ? 1e-9 : (yj - yi)) +
                  xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  static bool isStrokeInsideLasso(InkStroke stroke, List<Offset> polygon) {
    if (stroke.points.isEmpty || polygon.length < 3) return false;
    final polyBounds = _boundsOfOffsets(polygon, 0);
    if (!stroke.bounds.overlaps(polyBounds)) return false;
    int hits = 0;
    for (final pt in stroke.points) {
      if (isPointInPolygon(pt.offset, polygon)) hits++;
    }
    return hits >= math.max(1, (stroke.points.length * 0.45).ceil());
  }

  static double computeStrokeWidth(
    InkStroke stroke,
    StrokePoint prev,
    StrokePoint curr,
  ) {
    final base = stroke.width;
    switch (stroke.tool) {
      case PenToolType.ballpoint:
      case PenToolType.highlighter:
      case PenToolType.laser:
        return base;
      case PenToolType.fountain:
        final p = _effectivePressure(prev, curr);
        return (base * (0.42 + 0.78 * p)).clamp(base * 0.35, base * 1.45);
      case PenToolType.brush:
        final p = _effectivePressure(prev, curr);
        return (base * (0.25 + 1.05 * p)).clamp(base * 0.25, base * 1.7);
      case PenToolType.pencil:
        final p = _effectivePressure(prev, curr);
        return (base * (0.55 + 0.55 * p)).clamp(base * 0.45, base * 1.2);
      default:
        return base;
    }
  }

  static double _effectivePressure(StrokePoint prev, StrokePoint curr) {
    // Many Android devices emit 0.5 or 1.0 when touch/generic stylus lacks pressure;
    // blend actual pressure with subtle velocity-based modulation for natural strokes.
    final dist = (curr.offset - prev.offset).distance;
    final dt = math.max(1, curr.timestampMs - prev.timestampMs);
    final velocity = dist / dt; // px per ms
    final velFactor = (1.0 - (velocity / 3.0).clamp(0.0, 0.55));
    final p = curr.pressure.clamp(0.05, 1.0);
    if ((p - 0.5).abs() < 0.02 || (p - 1.0).abs() < 0.02) {
      return velFactor;
    }
    return (p * 0.75 + velFactor * 0.25).clamp(0.1, 1.0);
  }

  static Path buildSmoothPath(List<Offset> points) {
    final path = Path();
    if (points.isEmpty) return path;
    path.moveTo(points.first.dx, points.first.dy);
    if (points.length == 1) {
      path.lineTo(points.first.dx + 0.01, points.first.dy + 0.01);
      return path;
    }
    if (points.length == 2) {
      path.lineTo(points[1].dx, points[1].dy);
      return path;
    }
    for (int i = 1; i < points.length - 1; i++) {
      final mid = Offset(
        (points[i].dx + points[i + 1].dx) * 0.5,
        (points[i].dy + points[i + 1].dy) * 0.5,
      );
      path.quadraticBezierTo(points[i].dx, points[i].dy, mid.dx, mid.dy);
    }
    path.lineTo(points.last.dx, points.last.dy);
    return path;
  }

  static Rect _boundsOfOffsets(List<Offset> pts, double inflate) {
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
    return Rect.fromLTRB(
      minX - inflate,
      minY - inflate,
      maxX + inflate,
      maxY + inflate,
    );
  }
}
