import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/enums.dart';
import '../models/ink_models.dart';
import '../utils/stroke_utils.dart';

class InkCanvasPainter extends CustomPainter {
  const InkCanvasPainter({
    required this.strokes,
    required this.shapes,
    this.activeStroke,
    this.previewPoints,
    this.activeShape,
    this.laserPoints = const [],
    this.eraserCursor,
    this.eraserRadius = 18.0,
    this.lassoPolygon = const [],
    this.selectedStrokeIds = const {},
    this.selectedShapeIds = const {},
    this.selectionDelta = Offset.zero,
  });

  final List<InkStroke> strokes;
  final List<ShapeElement> shapes;
  final InkStroke? activeStroke;
  final List<StrokePoint>? previewPoints;
  final ShapeElement? activeShape;
  final List<StrokePoint> laserPoints;
  final Offset? eraserCursor;
  final double eraserRadius;
  final List<Offset> lassoPolygon;
  final Set<String> selectedStrokeIds;
  final Set<String> selectedShapeIds;
  final Offset selectionDelta;

  @override
  void paint(Canvas canvas, Size size) {
    paintInkAndShapes(
      canvas: canvas,
      strokes: strokes,
      shapes: shapes,
      selectedStrokeIds: selectedStrokeIds,
      selectedShapeIds: selectedShapeIds,
      selectionDelta: selectionDelta,
    );

    if (activeStroke != null) {
      drawStroke(canvas, activeStroke!, previewPoints: previewPoints);
    }
    if (activeShape != null) {
      drawShape(canvas, activeShape!);
    }

    if (laserPoints.isNotEmpty) {
      _drawLaserTrail(canvas, laserPoints);
    }

    if (lassoPolygon.length >= 2) {
      final path = Path()..moveTo(lassoPolygon.first.dx, lassoPolygon.first.dy);
      for (int i = 1; i < lassoPolygon.length; i++) {
        path.lineTo(lassoPolygon[i].dx, lassoPolygon[i].dy);
      }
      final fillPaint = Paint()
        ..color = const Color(0xFF4F46E5).withValues(alpha: 0.08)
        ..style = PaintingStyle.fill;
      final strokePaint = Paint()
        ..color = const Color(0xFF4F46E5)
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke;
      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, strokePaint);
    }

    if (eraserCursor != null) {
      final ringPaint = Paint()
        ..color = const Color(0xFFEF4444).withValues(alpha: 0.75)
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke;
      final fillPaint = Paint()
        ..color = const Color(0xFFEF4444).withValues(alpha: 0.12)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(eraserCursor!, eraserRadius, fillPaint);
      canvas.drawCircle(eraserCursor!, eraserRadius, ringPaint);
    }
  }

  static void paintInkAndShapes({
    required Canvas canvas,
    required List<InkStroke> strokes,
    required List<ShapeElement> shapes,
    Set<String> selectedStrokeIds = const {},
    Set<String> selectedShapeIds = const {},
    Offset selectionDelta = Offset.zero,
  }) {
    // Draw highlighters first so opaque ink reads clearly on top.
    for (final s in strokes) {
      if (s.tool == PenToolType.highlighter) {
        final isSel = selectedStrokeIds.contains(s.id);
        final drawTarget = isSel && selectionDelta != Offset.zero
            ? s.translate(selectionDelta.dx, selectionDelta.dy)
            : s;
        drawStroke(canvas, drawTarget, highlighted: isSel);
      }
    }

    for (final shape in shapes) {
      final isSel = selectedShapeIds.contains(shape.id);
      final target = isSel && selectionDelta != Offset.zero
          ? shape.translate(selectionDelta.dx, selectionDelta.dy)
          : shape;
      drawShape(canvas, target, highlighted: isSel);
    }

    for (final s in strokes) {
      if (s.tool != PenToolType.highlighter) {
        final isSel = selectedStrokeIds.contains(s.id);
        final drawTarget = isSel && selectionDelta != Offset.zero
            ? s.translate(selectionDelta.dx, selectionDelta.dy)
            : s;
        drawStroke(canvas, drawTarget, highlighted: isSel);
      }
    }
  }

  static void drawStroke(
    Canvas canvas,
    InkStroke stroke, {
    bool highlighted = false,
    List<StrokePoint>? previewPoints,
  }) {
    final points = previewPoints ?? stroke.points;
    if (points.isEmpty) return;
    final alpha = stroke.tool == PenToolType.pencil
        ? (stroke.opacity * 0.78).clamp(0.05, 1.0)
        : stroke.opacity.clamp(0.05, 1.0);
    final baseColor = stroke.color.withValues(alpha: alpha);

    if (highlighted) {
      final glowPaint = Paint()
        ..color = const Color(0xFF6366F1).withValues(alpha: 0.28)
        ..strokeWidth = stroke.width + 8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = StrokeUtils.buildSmoothPath(
        points.map((p) => p.offset).toList(),
      );
      canvas.drawPath(path, glowPaint);
    }

    if (points.length == 1) {
      final p = points.first;
      canvas.drawCircle(
        p.offset,
        math.max(1.0, stroke.width * 0.5),
        Paint()..color = baseColor,
      );
      return;
    }

    if (stroke.tool == PenToolType.ballpoint ||
        stroke.tool == PenToolType.highlighter ||
        stroke.isStraightLine) {
      final paint = Paint()
        ..color = baseColor
        ..strokeWidth = stroke.width
        ..strokeCap = stroke.tool == PenToolType.highlighter
            ? StrokeCap.square
            : StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = StrokeUtils.buildSmoothPath(
        points.map((p) => p.offset).toList(),
      );
      canvas.drawPath(path, paint);
      return;
    }

    // Variable pressure/velocity strokes (Fountain, Brush, Pencil)
    final paint = Paint()
      ..color = baseColor
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    for (int i = 1; i < points.length; i++) {
      final prev = points[i - 1];
      final curr = points[i];
      paint.strokeWidth = StrokeUtils.computeStrokeWidth(stroke, prev, curr);
      canvas.drawLine(prev.offset, curr.offset, paint);
    }
  }

  static void drawShape(
    Canvas canvas,
    ShapeElement shape, {
    bool highlighted = false,
  }) {
    final rect = shape.bounds;
    if (highlighted) {
      canvas.drawRect(
        rect.inflate(6),
        Paint()
          ..color = const Color(0xFF6366F1).withValues(alpha: 0.25)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
    }

    if (shape.fillColorValue != null &&
        shape.kind != ShapeKind.line &&
        shape.kind != ShapeKind.arrow &&
        shape.kind != ShapeKind.axes) {
      final fillPaint = Paint()
        ..color = Color(shape.fillColorValue!)
        ..style = PaintingStyle.fill;
      _paintShapeGeometry(canvas, shape, fillPaint, filled: true);
    }

    final strokePaint = Paint()
      ..color = Color(shape.strokeColorValue)
      ..strokeWidth = shape.strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    _paintShapeGeometry(canvas, shape, strokePaint, filled: false);
  }

  static void _paintShapeGeometry(
    Canvas canvas,
    ShapeElement shape,
    Paint paint, {
    required bool filled,
  }) {
    if (shape.kind == ShapeKind.line ||
        shape.kind == ShapeKind.arrow ||
        shape.kind == ShapeKind.axes) {
      if (!filled) {
        for (final (a, b) in StrokeUtils.lineSegments(shape)) {
          canvas.drawLine(a, b, paint);
        }
      }
      return;
    }
    canvas.drawPath(StrokeUtils.shapeOutline(shape), paint);
  }

  static void _drawLaserTrail(Canvas canvas, List<StrokePoint> points) {
    if (points.isEmpty) return;
    final path = StrokeUtils.buildSmoothPath(
      points.map((p) => p.offset).toList(),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFEF4444).withValues(alpha: 0.35)
        ..strokeWidth = 14
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFFF4D4D)
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );
    canvas.drawCircle(points.last.offset, 6.5, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant InkCanvasPainter oldDelegate) {
    // Gesture buffers grow in place, so identity alone misses motion.
    return (activeStroke != null && previewPoints != null) ||
        laserPoints.isNotEmpty ||
        lassoPolygon.isNotEmpty ||
        oldDelegate.strokes != strokes ||
        oldDelegate.shapes != shapes ||
        oldDelegate.activeStroke != activeStroke ||
        oldDelegate.previewPoints != previewPoints ||
        oldDelegate.activeShape != activeShape ||
        oldDelegate.laserPoints != laserPoints ||
        oldDelegate.eraserCursor != eraserCursor ||
        oldDelegate.eraserRadius != eraserRadius ||
        oldDelegate.lassoPolygon != lassoPolygon ||
        oldDelegate.selectedStrokeIds != selectedStrokeIds ||
        oldDelegate.selectedShapeIds != selectedShapeIds ||
        oldDelegate.selectionDelta != selectionDelta;
  }
}
