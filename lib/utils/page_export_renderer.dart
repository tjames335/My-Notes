import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/enums.dart';
import '../models/ink_models.dart';
import '../models/note_page.dart';
import '../widgets/ink_canvas_painter.dart';
import '../widgets/paper_painter.dart';
import 'stroke_utils.dart';
import 'text_placement.dart';

class PageExportRenderer {
  PageExportRenderer._();

  static Future<ui.Image?> _decodeFileImage(File file) async {
    if (!await file.exists()) {
      throw const FileSystemException('Missing page image');
    }
    final bytes = await file.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame().whenComplete(codec.dispose);
    return frame.image;
  }

  static Future<Uint8List> renderPageToPngBytes(
    NotePage page, {
    required Future<File> Function(String fileName) resolveAssetFile,
    bool includeUnrevealedTapes = true,
    double pixelRatio = 2.0,
  }) async {
    final loadedImages = <ui.Image>[];
    try {
      ui.Image? pdfImg;
      if (page.pdfBackgroundFile != null) {
        final f = await resolveAssetFile(page.pdfBackgroundFile!);
        pdfImg = await _decodeFileImage(f);
        if (pdfImg != null) loadedImages.add(pdfImg);
      }

      final elementImages = <String, ui.Image>{};
      for (final imgEl in page.images) {
        final f = await resolveAssetFile(imgEl.imageFileName);
        final decoded = await _decodeFileImage(f);
        if (decoded != null) {
          loadedImages.add(decoded);
          elementImages[imgEl.id] = decoded;
        }
      }

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.scale(pixelRatio, pixelRatio);

      final size = Size(page.width, page.height);
      PaperPainter.paintPaper(
        canvas: canvas,
        size: size,
        template: page.template,
        paperColor: page.paperColor,
        pdfImage: pdfImg,
        pdfBackgroundHeight: page.pdfBackgroundHeight,
      );

      // Inserted images (below ink)
      for (final imgEl in page.images) {
        final decoded = elementImages[imgEl.id];
        if (decoded == null) continue;
        final src = Rect.fromLTWH(
          0,
          0,
          decoded.width.toDouble(),
          decoded.height.toDouble(),
        );
        canvas.drawImageRect(
          decoded,
          src,
          imgEl.rect,
          Paint()
            ..color = Colors.white.withValues(alpha: imgEl.opacity)
            ..filterQuality = FilterQuality.medium,
        );
      }

      // Sticky notes (below ink so handwriting on sticky notes renders on top)
      for (final sn in page.stickyNotes) {
        final rect = sn.rect;
        final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(10));
        canvas.drawRRect(rrect, Paint()..color = sn.color.fill);
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = sn.color.border
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
        if (!sn.minimized && sn.text.isNotEmpty) {
          final tp = TextPainter(
            text: TextSpan(
              text: sn.text,
              style: TextStyle(
                color: sn.color.textColor,
                fontFamilyFallback: const ['NotoMyanmar'],
                fontSize: 14,
                height: 1.35,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout(
            maxWidth: (sn.width - 20).clamp(0.0, math.max(0.0, page.width)),
          );
          canvas.save();
          canvas.clipRect(rect);
          tp.paint(canvas, Offset(sn.x + 10, sn.y + 16));
          canvas.restore();
          tp.dispose();
        }
      }

      // Vector strokes and shapes
      InkCanvasPainter.paintInkAndShapes(
        canvas: canvas,
        strokes: page.strokes,
        shapes: page.shapes,
      );

      // Typed text boxes
      for (final tb in page.textBoxes) {
        if (tb.bgColorValue != null) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(tb.rect, const Radius.circular(6)),
            Paint()..color = Color(tb.bgColorValue!),
          );
        }
        if (tb.text.isNotEmpty) {
          final tp = TextPainter(
            text: TextSpan(
              text: tb.text,
              style: TextPlacement.styleFor(tb, tb.fontSize),
            ),
            textDirection: TextDirection.ltr,
            textAlign: tb.align.toFlutterTextAlign(),
          );
          final origin = Offset(tb.x + 6, tb.y + 6);
          if (tb.isConvertedText) {
            final area = Size(
              math.max(1, tb.width - 12),
              math.max(1, tb.height - 12),
            );
            final single = TextPlacement.singleLine(tb, TextScaler.noScaling);
            tp.layout(maxWidth: single ? double.infinity : area.width);
            final fitted = applyBoxFit(BoxFit.scaleDown, tp.size, area);
            final target = TextPlacement.alignment(
              tb,
            ).inscribe(fitted.destination, origin & area);
            if (!tp.size.isEmpty) {
              canvas.save();
              canvas.translate(target.left, target.top);
              canvas.scale(target.height / tp.height);
              tp.paint(canvas, Offset.zero);
              canvas.restore();
            }
          } else {
            tp.layout(
              maxWidth: (tb.width - 12).clamp(0.0, math.max(0.0, page.width)),
            );
            tp.paint(canvas, origin);
          }
          tp.dispose();
        }
      }

      // Active recall tape
      if (includeUnrevealedTapes) {
        for (final tape in page.tapes) {
          if (tape.revealed) continue;
          final rrect = RRect.fromRectAndRadius(
            tape.rect,
            const Radius.circular(6),
          );
          canvas.drawRRect(
            rrect,
            Paint()..color = Color(tape.colorValue).withValues(alpha: 1.0),
          );
        }
      }

      final picture = recorder.endRecording();
      ui.Image? outImage;
      try {
        outImage = await picture.toImage(
          (page.width * pixelRatio).round(),
          (page.height * pixelRatio).round(),
        );
        final byteData = await outImage.toByteData(
          format: ui.ImageByteFormat.png,
        );
        return byteData!.buffer.asUint8List();
      } finally {
        outImage?.dispose();
        picture.dispose();
      }
    } finally {
      for (final img in loadedImages) {
        img.dispose();
      }
    }
  }

  /// Renders handwritten strokes onto a clean high-contrast white background
  /// without template lines, dark backgrounds, or highlighters so OCR works
  /// reliably across paper styles, ink colors, and handwriting styles.
  static Future<Uint8List> renderStrokesForOcr({
    required List<InkStroke> strokes,
    required Rect bounds,
    double scale = 2.0,
    double padding = 32.0,
    double shearX = 0.0,
    double? strokeWidthOverride,
    double strokeWidthScale = 1.0,
  }) async {
    final extraX = (bounds.height * shearX.abs()).ceilToDouble();
    final logicalW = math.max(64.0, bounds.width + padding * 2 + extraX);
    final logicalH = math.max(48.0, bounds.height + padding * 2);
    final outW = (logicalW * scale).round().clamp(32, 4096);
    final outH = (logicalH * scale).round().clamp(32, 4096);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(outW / logicalW, outH / logicalH);

    // Pure white background for maximum OCR contrast
    canvas.drawRect(
      Rect.fromLTWH(0, 0, logicalW, logicalH),
      Paint()..color = Colors.white,
    );

    final centerY = bounds.top + bounds.height * 0.5;
    final offsetX =
        padding + (shearX > 0 ? extraX * 0.5 : extraX * 0.5) - bounds.left;
    final offsetY = padding - bounds.top;

    for (final stroke in strokes) {
      if (stroke.tool == PenToolType.highlighter ||
          stroke.tool == PenToolType.laser ||
          stroke.points.isEmpty) {
        continue;
      }

      final w =
          strokeWidthOverride ??
          (stroke.width * strokeWidthScale).clamp(2.4, 8.5);
      final paint = Paint()
        ..color = Colors.black
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      Offset mapPoint(StrokePoint p) {
        final sx = p.x + shearX * (p.y - centerY);
        return Offset(sx + offsetX, p.y + offsetY);
      }

      if (stroke.points.length == 1) {
        canvas.drawCircle(
          mapPoint(stroke.points.first),
          math.max(1.5, w * 0.5),
          Paint()..color = Colors.black,
        );
        continue;
      }

      final mapped = stroke.points.map(mapPoint).toList();
      final path = StrokeUtils.buildSmoothPath(mapped);
      canvas.drawPath(path, paint);
    }

    final picture = recorder.endRecording();
    ui.Image? img;
    try {
      img = await picture.toImage(outW, outH);
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      return byteData!.buffer.asUint8List();
    } finally {
      img?.dispose();
      picture.dispose();
    }
  }
}
