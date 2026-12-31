import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/ink_models.dart';
import '../models/note_page.dart';

class TextPlacement {
  static TextStyle styleFor(
    TextElement box,
    double size, {
    bool fromInk = false,
  }) => TextStyle(
    color: Color(box.colorValue),
    fontFamily: box.fontFamily,
    fontFamilyFallback: const ['NotoMyanmar'],
    fontSize: size,
    // Myanmar marks extend above and below a Latin-sized line.
    height: box.isConvertedMyanmar || (fromInk && box.fontFamily != null)
        ? kTextHeightNone
        : 1.35,
    letterSpacing: 0.0,
    wordSpacing: 0.0,
    fontWeight: box.bold ? FontWeight.w700 : FontWeight.w400,
    fontStyle: box.italic ? FontStyle.italic : FontStyle.normal,
  );

  // Keep one-line conversions together even if the device's font metrics
  // changed after saving. Preserve wrapping for boxes sized for multiple lines.
  static bool singleLine(TextElement box, TextScaler scaler) =>
      !box.text.contains('\n') &&
      box.height - 12 < 2 * scaler.scale(box.fontSize) * 1.35;

  static Alignment alignment(TextElement box) =>
      switch (box.align.toFlutterTextAlign()) {
        TextAlign.center => Alignment.topCenter,
        TextAlign.right => Alignment.topRight,
        _ => Alignment.topLeft,
      };

  static TextElement fit(
    TextElement box,
    NotePage page,
    TextScaler scaler, {
    Rect? inkBounds,
    bool limitWidth = false,
    List<TextElement> placed = const [],
  }) {
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    );
    try {
      var size = box.fontSize;
      const double pad = 16.0;
      void measure(double maxWidth) {
        painter.text = TextSpan(
          text: box.text,
          style: styleFor(box, size, fromInk: inkBounds != null),
        );
        painter.layout(maxWidth: maxWidth);
      }

      final available = math.max(1.0, page.width - pad);
      measure(double.infinity);
      if (inkBounds != null && limitWidth && painter.width > 0) {
        final target = math.max(20.0, inkBounds.width);
        size = (size * target / painter.width).clamp(
          math.min(12.0, size),
          size,
        );
        measure(double.infinity);
      }
      final natural = painter.width.ceilToDouble() + pad;
      final width = math.min(
        page.width,
        math.max(inkBounds == null ? box.width : 24.0, natural),
      );
      measure(math.min(available, math.max(1.0, width - pad)));
      final height = math.max(
        inkBounds == null ? box.height : 0.0,
        painter.height.ceilToDouble() + pad,
      );
      final x = box.x.clamp(0.0, page.width - width);
      final y = (inkBounds == null ? box.y : inkBounds.center.dy - height / 2)
          .clamp(0.0, math.max(0.0, page.height - height))
          .toDouble();
      final obstacles = [
        ...page.textBoxes.where((t) => t.id != box.id),
        ...placed,
      ];
      Offset? best;
      var score = double.infinity;
      void consider(double dx, double dy) {
        if (dx < 0 ||
            dy < 0 ||
            dx + width > page.width + .001 ||
            dy + height > page.height + .001) {
          return;
        }
        final cost =
            (dx - x).abs() + (dy - y).abs() * 2 + (dx < x - 1 ? width : 0);
        if (cost >= score) return;
        final r = Rect.fromLTWH(dx, dy, width, height);
        if (obstacles.any((t) => t.rect.overlaps(r))) return;
        best = Offset(dx, dy);
        score = cost;
      }

      consider(x, y);
      if (best == null) {
        for (final t in obstacles) {
          consider(t.rect.right, y);
          consider(t.rect.left - width, y);
          consider(x, t.rect.bottom);
          consider(x, t.rect.top - height);
          consider(0, t.rect.bottom);
        }
      }
      // Keep all text accessible even on a completely filled page.
      final pos =
          best ??
          Offset(
            x,
            obstacles.fold<double>(0, (v, t) => math.max(v, t.rect.bottom)),
          );
      return box.copyWith(
        x: pos.dx,
        y: pos.dy,
        width: width,
        height: height,
        fontSize: size,
      );
    } finally {
      painter.dispose();
    }
  }
}
