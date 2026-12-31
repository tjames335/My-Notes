import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/enums.dart';

class PaperPainter extends CustomPainter {
  const PaperPainter({
    required this.template,
    required this.paperColor,
    this.pdfImage,
    this.pdfBackgroundHeight,
  });

  final PaperTemplate template;
  final PaperColorPreset paperColor;
  final ui.Image? pdfImage;
  final double? pdfBackgroundHeight;

  @override
  void paint(Canvas canvas, Size size) {
    paintPaper(
      canvas: canvas,
      size: size,
      template: template,
      paperColor: paperColor,
      pdfImage: pdfImage,
      pdfBackgroundHeight: pdfBackgroundHeight,
    );
  }

  static void paintPaper({
    required Canvas canvas,
    required Size size,
    required PaperTemplate template,
    required PaperColorPreset paperColor,
    ui.Image? pdfImage,
    double? pdfBackgroundHeight,
  }) {
    final bgPaint = Paint()..color = paperColor.background;
    canvas.drawRect(Offset.zero & size, bgPaint);

    if (pdfImage != null) {
      final src = Rect.fromLTWH(
        0,
        0,
        pdfImage.width.toDouble(),
        pdfImage.height.toDouble(),
      );
      final dst = Rect.fromLTWH(
        0,
        0,
        size.width,
        pdfBackgroundHeight ?? size.height,
      );
      canvas.drawImageRect(
        pdfImage,
        src,
        dst,
        Paint()..filterQuality = FilterQuality.medium,
      );
      return;
    }

    final linePaint = Paint()
      ..color = paperColor.lineColor
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    final accentPaint = Paint()
      ..color = paperColor.accentLineColor
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    switch (template) {
      case PaperTemplate.blank:
        break;

      case PaperTemplate.ruled:
        _drawRuled(canvas, size, linePaint, accentPaint, spacing: 32.0);
        break;

      case PaperTemplate.wideRuled:
        _drawRuled(canvas, size, linePaint, accentPaint, spacing: 44.0);
        break;

      case PaperTemplate.grid:
        const step = 28.0;
        final majorPaint = Paint()
          ..color = paperColor.lineColor.withValues(alpha: 0.95)
          ..strokeWidth = 1.3;
        final minorPaint = Paint()
          ..color = paperColor.lineColor.withValues(alpha: 0.55)
          ..strokeWidth = 0.8;
        int col = 0;
        for (double x = step; x < size.width; x += step) {
          col++;
          canvas.drawLine(
            Offset(x, 0),
            Offset(x, size.height),
            col % 5 == 0 ? majorPaint : minorPaint,
          );
        }
        int row = 0;
        for (double y = step; y < size.height; y += step) {
          row++;
          canvas.drawLine(
            Offset(0, y),
            Offset(size.width, y),
            row % 5 == 0 ? majorPaint : minorPaint,
          );
        }
        break;

      case PaperTemplate.dotted:
        const step = 26.0;
        final dotPaint = Paint()
          ..color = paperColor.lineColor
          ..style = PaintingStyle.fill;
        for (double y = step; y < size.height; y += step) {
          for (double x = step; x < size.width; x += step) {
            canvas.drawCircle(Offset(x, y), 1.45, dotPaint);
          }
        }
        break;

      case PaperTemplate.cornell:
        final headerBottom = size.height * 0.095;
        final summaryTop = size.height * 0.84;
        final cueRight = size.width * 0.24;

        // Horizontal lines inside notes & summary area
        for (double y = headerBottom + 34; y < size.height - 20; y += 34) {
          final startX = y < summaryTop ? cueRight : 28.0;
          canvas.drawLine(
            Offset(startX, y),
            Offset(size.width - 28, y),
            linePaint,
          );
        }

        // Cue column divider, header line, summary divider
        canvas.drawLine(
          Offset(28, headerBottom),
          Offset(size.width - 28, headerBottom),
          accentPaint,
        );
        canvas.drawLine(
          Offset(cueRight, headerBottom),
          Offset(cueRight, summaryTop),
          accentPaint,
        );
        canvas.drawLine(
          Offset(28, summaryTop),
          Offset(size.width - 28, summaryTop),
          accentPaint,
        );
        break;

      case PaperTemplate.musicStaff:
        const staffGap = 11.0;
        const groupGap = 72.0;
        double y = 70.0;
        while (y + staffGap * 4 < size.height - 40) {
          for (int line = 0; line < 5; line++) {
            final ly = y + line * staffGap;
            canvas.drawLine(
              Offset(42, ly),
              Offset(size.width - 42, ly),
              linePaint,
            );
          }
          y += staffGap * 4 + groupGap;
        }
        break;

      case PaperTemplate.planner:
        final margin = 32.0;
        final top = 84.0;
        final innerW = size.width - margin * 2;
        final innerH = size.height - top - margin;
        final colW = innerW / 2;
        final rowH = innerH / 4;

        // Header line
        canvas.drawLine(
          Offset(margin, top - 14),
          Offset(size.width - margin, top - 14),
          accentPaint,
        );

        // 8 boxes (Mon..Sun + Notes/Goals)
        final labels = [
          'Monday',
          'Tuesday',
          'Wednesday',
          'Thursday',
          'Friday',
          'Saturday',
          'Sunday',
          'Weekly Goals',
        ];
        final textColor = paperColor.defaultInkColor.withValues(alpha: 0.55);
        for (int i = 0; i < 8; i++) {
          final r = i ~/ 2;
          final c = i % 2;
          final box = Rect.fromLTWH(
            margin + c * colW + 6,
            top + r * rowH + 6,
            colW - 12,
            rowH - 12,
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(box, const Radius.circular(10)),
            accentPaint,
          );
          // Subtle inner lines
          for (double ly = box.top + 40; ly < box.bottom - 10; ly += 28) {
            canvas.drawLine(
              Offset(box.left + 10, ly),
              Offset(box.right - 10, ly),
              linePaint,
            );
          }
          final tp = TextPainter(
            text: TextSpan(
              text: labels[i],
              style: TextStyle(
                color: textColor,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          tp.paint(canvas, Offset(box.left + 12, box.top + 10));
          tp.dispose();
        }
        break;
    }
  }

  static void _drawRuled(
    Canvas canvas,
    Size size,
    Paint linePaint,
    Paint accentPaint, {
    required double spacing,
  }) {
    final topMargin = 88.0;
    final leftMargin = 76.0;
    for (double y = topMargin; y < size.height - 24; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
    canvas.drawLine(
      Offset(leftMargin, 0),
      Offset(leftMargin, size.height),
      accentPaint,
    );
  }

  @override
  bool shouldRepaint(covariant PaperPainter oldDelegate) {
    return oldDelegate.template != template ||
        oldDelegate.paperColor != paperColor ||
        oldDelegate.pdfBackgroundHeight != pdfBackgroundHeight ||
        oldDelegate.pdfImage != pdfImage;
  }
}
