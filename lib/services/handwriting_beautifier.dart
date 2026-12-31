import 'dart:math' as math;
import 'dart:ui';

import '../models/enums.dart';
import '../models/ink_models.dart';
import 'smart_ink.dart';

enum HandwritingFormatStyle {
  neatPrint(
    'Neat Print',
    'Clean upright printed handwriting',
    PenToolType.fountain,
  ),
  cleanCursive(
    'Clean Cursive',
    'Flowing connected cursive script',
    PenToolType.fountain,
  ),
  elegantItalic(
    'Elegant Italic',
    'Refined slanted fountain script',
    PenToolType.fountain,
  ),
  calligraphyBrush(
    'Calligraphy',
    'Expressive thick-thin brush lettering',
    PenToolType.brush,
  ),
  architecturalCaps(
    'Architectural',
    'Crisp uniform uppercase lettering',
    PenToolType.ballpoint,
  ),
  automatic(
    'Auto',
    'Leave a small space between words. Both models run on device. '
    'Accepted words become editable text. Use the hand tool to select text and restore its ink.',
    PenToolType.fountain,
  ),
  burmese(
    'Burmese',
    'Convert to Myanmar Unicode text. Choose the hand tool and double-tap the text to edit it.',
    PenToolType.fountain,
  );

  const HandwritingFormatStyle(this.label, this.description, this.penTool);
  final String label;
  final String description;
  final PenToolType penTool;

  String get languageCode => switch (this) {
    automatic => 'auto',
    burmese => 'my',
    _ => 'en',
  };
}

/// Converts recognized handwriting text into clean, styled handwriting strokes
/// across multiple formats (Neat Print, Clean Cursive, Elegant Italic,
/// Calligraphy Brush, and Architectural Caps).
class HandwritingBeautifier {
  HandwritingBeautifier._();

  static int dominantInkColor(List<InkStroke> strokes, int fallbackColor) {
    final counts = <int, int>{};
    for (final s in strokes) {
      if (s.tool == PenToolType.highlighter || s.tool == PenToolType.laser) {
        continue;
      }
      counts[s.colorValue] = (counts[s.colorValue] ?? 0) + s.points.length;
    }
    if (counts.isEmpty) return fallbackColor;
    int bestColor = fallbackColor;
    int bestWeight = -1;
    counts.forEach((c, w) {
      if (w > bestWeight) {
        bestWeight = w;
        bestColor = c;
      }
    });
    return bestColor;
  }

  static const _spacedOperators = {'+', '−', '=', '×', '÷', '<', '>'};

  static String _normalizeGlyphChar(String ch) => switch (ch) {
    '’' || '‘' => "'",
    '“' || '”' => '"',
    _ => ch,
  };

  static String _formatLineCase(String line, HandwritingFormatStyle style) {
    if (style != HandwritingFormatStyle.architecturalCaps) return line;
    if (!SmartInk.hasMath(line)) return line.toUpperCase();
    // Limit case preservation to the expression and the operands of
    // separated operators. Surrounding prose still follows the style.
    final tokens = RegExp(r'\S+').allMatches(line).toList();
    final math = <int>{};
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i][0]!;
      if (!SmartInk.hasMath(token)) continue;
      math.add(i);
      if (SmartInk.hasMath(token[0])) math.add(i - 1);
      if (SmartInk.hasMath(token[token.length - 1])) math.add(i + 1);
    }
    var index = 0;
    return line.replaceAllMapped(RegExp(r'\S+'), (match) {
      final word = match[0]!;
      return math.contains(index++) ? word : word.toUpperCase();
    });
  }

  static bool canRender(String text, HandwritingFormatStyle style) {
    final value = text
        .split('\n')
        .map((line) => _formatLineCase(line, style))
        .join('\n');
    return value.trim().isNotEmpty && value.split('').every((raw) {
      final ch = _normalizeGlyphChar(raw);
      return ch == ' ' ||
          ch == '\n' ||
          _baseGlyphs.containsKey(ch) ||
          (style == HandwritingFormatStyle.cleanCursive &&
              _cursiveLowerGlyphs.containsKey(ch));
    });
  }

  static List<InkStroke> synthesizeLines({
    required List<({String text, Rect bounds})> lines,
    required HandwritingFormatStyle style,
    required int colorValue,
    required double baseWidth,
    required double maxPageWidth,
    required String Function() nextId,
  }) {
    if (style.languageCode != 'en') return const [];
    final out = <InkStroke>[];
    for (final line in lines) {
      final cleaned = line.text.trim();
      if (cleaned.isEmpty) continue;
      out.addAll(
        synthesizeText(
          text: cleaned,
          targetBounds: line.bounds,
          style: style,
          colorValue: colorValue,
          baseWidth: baseWidth,
          maxPageWidth: maxPageWidth,
          nextId: nextId,
        ),
      );
    }
    return out;
  }

  static final _tallOrDescender = RegExp(r'[A-Z0-9bdfhijkltgjpqy!?\(\)\[\]\{\}\/\\|@\$&%#]');

  static List<InkStroke> synthesizeText({
    required String text,
    required Rect targetBounds,
    required HandwritingFormatStyle style,
    required int colorValue,
    required double baseWidth,
    required double maxPageWidth,
    required String Function() nextId,
    double? lineHeightOverride,
    double? baselineYOverride,
    double? startXOverride,
  }) {
    if (style.languageCode != 'en') return const [];
    final rawLines = text.split('\n');
    if (rawLines.isEmpty) return const [];

    final rawLineHeight = targetBounds.height / math.max(1, rawLines.length);
    final isXHeightOnly = lineHeightOverride == null &&
        rawLines.length == 1 &&
        style != HandwritingFormatStyle.architecturalCaps &&
        !_tallOrDescender.hasMatch(text.trim()) &&
        RegExp(r'[a-z]').hasMatch(text);
    final lineHeight = (lineHeightOverride ??
            (isXHeightOnly ? rawLineHeight * 1.45 : rawLineHeight))
        .clamp(28.0, 64.0)
        .toDouble();
    final lineSpacing = lineHeight * 1.32;
    final startX = (startXOverride ?? targetBounds.left)
        .clamp(20.0, math.max(20.0, maxPageWidth - 140.0))
        .toDouble();
    final double startY;
    if (baselineYOverride != null) {
      startY = (baselineYOverride - lineHeight * 0.86)
          .clamp(16.0, 10000.0)
          .toDouble();
    } else if (isXHeightOnly) {
      // Shift upward so the x-height band matches a full line's baseline.
      startY = (targetBounds.bottom - lineHeight * 0.86)
          .clamp(16.0, 10000.0)
          .toDouble();
    } else {
      startY = targetBounds.top.clamp(16.0, 10000.0).toDouble();
    }
    final usableRight = math.max(startX + 120.0, maxPageWidth - 20.0);

    final shearX = switch (style) {
      HandwritingFormatStyle.elegantItalic => -0.25,
      HandwritingFormatStyle.calligraphyBrush => -0.14,
      HandwritingFormatStyle.cleanCursive => -0.18,
      _ => 0.0,
    };

    final strokeWidth = switch (style) {
      HandwritingFormatStyle.calligraphyBrush =>
        (baseWidth * 1.35).clamp(2.8, 7.5),
      HandwritingFormatStyle.architecturalCaps =>
        (baseWidth * 0.85).clamp(1.8, 4.2),
      _ => baseWidth.clamp(2.0, 5.2),
    };

    final result = <InkStroke>[];
    double cursorY = startY;
    final baseTimestamp = DateTime.now().millisecondsSinceEpoch;
    int tOffset = 0;

    for (final rawLine in rawLines) {
      final lineStr = _formatLineCase(rawLine, style);
      if (lineStr.trim().isEmpty) {
        cursorY += lineSpacing;
        continue;
      }

      double cursorX = startX;
      // In Clean Cursive mode, join consecutive lowercase letters in a word.
      List<Offset>? activeCursiveChain;

      void flushCursiveChain() {
        if (activeCursiveChain != null && activeCursiveChain!.length >= 2) {
          result.add(
            _buildStyledStroke(
              id: nextId(),
              points: activeCursiveChain!,
              style: style,
              colorValue: colorValue,
              width: strokeWidth,
              midY: cursorY + lineHeight * 0.5,
              shearX: shearX,
              createdAtMs: baseTimestamp + tOffset,
            ),
          );
          tOffset += 40;
        }
        activeCursiveChain = null;
      }

      for (int idx = 0; idx < lineStr.length; idx++) {
        final ch = _normalizeGlyphChar(lineStr[idx]);
        if (ch == ' ') {
          flushCursiveChain();
          cursorX += lineHeight * 0.36;
          if (cursorX > usableRight - lineHeight * 0.8) {
            cursorX = startX;
            cursorY += lineSpacing;
          }
          continue;
        }

        final isSpacedOp = _spacedOperators.contains(ch);
        final prevIsNonSpace = idx > 0 && lineStr[idx - 1] != ' ';
        final nextIsNonSpace =
            idx + 1 < lineStr.length && lineStr[idx + 1] != ' ';
        final opPadBefore =
            (isSpacedOp && prevIsNonSpace && cursorX > startX)
                ? lineHeight * 0.08
                : 0.0;
        final opPadAfter =
            (isSpacedOp && nextIsNonSpace) ? lineHeight * 0.08 : 0.0;

        final spec = _glyphFor(ch, cursive: style == HandwritingFormatStyle.cleanCursive);
        final glyphW = lineHeight * spec.advance;
        if (cursorX + opPadBefore + glyphW > usableRight && cursorX > startX) {
          flushCursiveChain();
          cursorX = startX;
          cursorY += lineSpacing;
        } else {
          cursorX += opPadBefore;
        }

        final scaledStrokes = <List<Offset>>[
          for (final s in spec.strokes)
            [
              for (final p in s)
                Offset(cursorX + p.dx * lineHeight, cursorY + p.dy * lineHeight),
            ],
        ];

        final canConnectCursive = style == HandwritingFormatStyle.cleanCursive &&
            spec.connectable &&
            scaledStrokes.isNotEmpty;

        if (canConnectCursive) {
          final mainStroke = scaledStrokes.first;
          if (activeCursiveChain != null && activeCursiveChain!.isNotEmpty) {
            final prevEnd = activeCursiveChain!.last;
            final nextStart = mainStroke.first;
            final ctrl = Offset(
              (prevEnd.dx + nextStart.dx) * 0.5,
              math.max(prevEnd.dy, nextStart.dy) + lineHeight * 0.05,
            );
            activeCursiveChain!.addAll(_quadSample(prevEnd, ctrl, nextStart, 4).skip(1));
            activeCursiveChain!.addAll(mainStroke.skip(1));
          } else {
            activeCursiveChain = List<Offset>.from(mainStroke);
          }
          // Any secondary strokes (like i/j dot or t crossbar) are emitted separately.
          for (int k = 1; k < scaledStrokes.length; k++) {
            result.add(
              _buildStyledStroke(
                id: nextId(),
                points: scaledStrokes[k],
                style: style,
                colorValue: colorValue,
                width: strokeWidth,
                midY: cursorY + lineHeight * 0.5,
                shearX: shearX,
                createdAtMs: baseTimestamp + tOffset,
              ),
            );
            tOffset += 20;
          }
        } else {
          flushCursiveChain();
          for (final s in scaledStrokes) {
            result.add(
              _buildStyledStroke(
                id: nextId(),
                points: s,
                style: style,
                colorValue: colorValue,
                width: strokeWidth,
                midY: cursorY + lineHeight * 0.5,
                shearX: shearX,
                createdAtMs: baseTimestamp + tOffset,
              ),
            );
            tOffset += 25;
          }
        }

        cursorX += glyphW +
            opPadAfter +
            (style == HandwritingFormatStyle.cleanCursive
                ? lineHeight * 0.04
                : lineHeight * 0.09);
      }

      flushCursiveChain();
      cursorY += lineSpacing;
    }

    return result;
  }

  static InkStroke _buildStyledStroke({
    required String id,
    required List<Offset> points,
    required HandwritingFormatStyle style,
    required int colorValue,
    required double width,
    required double midY,
    required double shearX,
    required int createdAtMs,
  }) {
    final sheared = shearX == 0.0
        ? points
        : [
            for (final p in points)
              Offset(p.dx + shearX * (p.dy - midY), p.dy),
          ];

    final dense = _subdivideSmooth(sheared);
    final strokePoints = <StrokePoint>[];
    for (int i = 0; i < dense.length; i++) {
      final p = dense[i];
      double pressure = 0.55;
      if (i > 0 && style.penTool != PenToolType.ballpoint) {
        final dy = p.dy - dense[i - 1].dy;
        final dx = p.dx - dense[i - 1].dx;
        final len = math.max(0.01, math.sqrt(dx * dx + dy * dy));
        final downRatio = (dy / len).clamp(-1.0, 1.0);
        if (style == HandwritingFormatStyle.calligraphyBrush) {
          pressure = (0.58 + downRatio * 0.36).clamp(0.18, 0.96);
        } else {
          pressure = (0.54 + downRatio * 0.24).clamp(0.25, 0.85);
        }
      }
      strokePoints.add(
        StrokePoint(
          x: p.dx,
          y: p.dy,
          pressure: pressure,
          timestampMs: createdAtMs + i * 10,
        ),
      );
    }

    return InkStroke(
      id: id,
      tool: style.penTool,
      colorValue: colorValue,
      width: width,
      opacity: 1.0,
      createdAtMs: createdAtMs,
      points: strokePoints,
    );
  }

  static List<Offset> _subdivideSmooth(List<Offset> pts) {
    if (pts.length <= 2) return pts;
    final out = <Offset>[pts.first];
    for (int i = 1; i < pts.length - 1; i++) {
      final p0 = pts[i - 1];
      final p1 = pts[i];
      final p2 = pts[i + 1];
      final m1 = Offset((p0.dx + p1.dx) * 0.5, (p0.dy + p1.dy) * 0.5);
      final m2 = Offset((p1.dx + p2.dx) * 0.5, (p1.dy + p2.dy) * 0.5);
      if (i == 1) {
        out.addAll(_quadSample(p0, p1, m2, 3).skip(1));
      } else {
        out.addAll(_quadSample(m1, p1, m2, 3).skip(1));
      }
    }
    out.add(pts.last);
    return out;
  }

  static List<Offset> _quadSample(Offset a, Offset b, Offset c, int steps) {
    final pts = <Offset>[];
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final inv = 1.0 - t;
      pts.add(
        Offset(
          inv * inv * a.dx + 2 * inv * t * b.dx + t * t * c.dx,
          inv * inv * a.dy + 2 * inv * t * b.dy + t * t * c.dy,
        ),
      );
    }
    return pts;
  }

  static _GlyphSpec _glyphFor(String ch, {required bool cursive}) {
    final normalized = _normalizeGlyphChar(ch);
    if (cursive && _cursiveLowerGlyphs.containsKey(normalized)) {
      return _cursiveLowerGlyphs[normalized]!;
    }
    return _baseGlyphs[normalized] ?? _fallbackGlyph;
  }

  static const _fallbackGlyph = _GlyphSpec(
    advance: 0.45,
    strokes: [
      [Offset(0.1, 0.3), Offset(0.4, 0.3), Offset(0.4, 0.8), Offset(0.1, 0.8), Offset(0.1, 0.3)],
    ],
  );

  static final Map<String, _GlyphSpec> _cursiveLowerGlyphs = {
    'a': const _GlyphSpec(advance: 0.50, connectable: true, strokes: [
      [Offset(0.06, 0.78), Offset(0.28, 0.46), Offset(0.42, 0.48), Offset(0.20, 0.46), Offset(0.12, 0.68), Offset(0.26, 0.84), Offset(0.44, 0.64), Offset(0.44, 0.46), Offset(0.44, 0.84), Offset(0.50, 0.78)],
    ]),
    'b': const _GlyphSpec(advance: 0.48, connectable: true, strokes: [
      [Offset(0.04, 0.78), Offset(0.28, 0.28), Offset(0.26, 0.12), Offset(0.16, 0.20), Offset(0.16, 0.84), Offset(0.38, 0.82), Offset(0.46, 0.64), Offset(0.34, 0.48), Offset(0.18, 0.56), Offset(0.48, 0.66)],
    ]),
    'c': const _GlyphSpec(advance: 0.44, connectable: true, strokes: [
      [Offset(0.06, 0.76), Offset(0.26, 0.48), Offset(0.40, 0.50), Offset(0.24, 0.46), Offset(0.12, 0.66), Offset(0.24, 0.84), Offset(0.44, 0.78)],
    ]),
    'd': const _GlyphSpec(advance: 0.50, connectable: true, strokes: [
      [Offset(0.06, 0.78), Offset(0.28, 0.46), Offset(0.42, 0.48), Offset(0.20, 0.48), Offset(0.12, 0.68), Offset(0.26, 0.84), Offset(0.44, 0.62), Offset(0.44, 0.14), Offset(0.44, 0.84), Offset(0.50, 0.78)],
    ]),
    'e': const _GlyphSpec(advance: 0.44, connectable: true, strokes: [
      [Offset(0.04, 0.76), Offset(0.32, 0.58), Offset(0.34, 0.44), Offset(0.18, 0.46), Offset(0.12, 0.68), Offset(0.26, 0.84), Offset(0.44, 0.76)],
    ]),
    'f': const _GlyphSpec(advance: 0.42, connectable: true, strokes: [
      [Offset(0.06, 0.76), Offset(0.34, 0.24), Offset(0.30, 0.10), Offset(0.20, 0.18), Offset(0.20, 0.96), Offset(0.28, 0.94), Offset(0.22, 0.72), Offset(0.42, 0.76)],
    ]),
    'g': const _GlyphSpec(advance: 0.48, connectable: true, strokes: [
      [Offset(0.06, 0.76), Offset(0.28, 0.46), Offset(0.40, 0.48), Offset(0.18, 0.48), Offset(0.12, 0.68), Offset(0.28, 0.82), Offset(0.42, 0.60), Offset(0.42, 0.46), Offset(0.42, 0.98), Offset(0.26, 1.02), Offset(0.22, 0.92), Offset(0.48, 0.76)],
    ]),
    'h': const _GlyphSpec(advance: 0.50, connectable: true, strokes: [
      [Offset(0.04, 0.76), Offset(0.26, 0.24), Offset(0.22, 0.12), Offset(0.14, 0.22), Offset(0.14, 0.84), Offset(0.18, 0.56), Offset(0.34, 0.46), Offset(0.44, 0.58), Offset(0.44, 0.84), Offset(0.50, 0.78)],
    ]),
    'i': const _GlyphSpec(advance: 0.26, connectable: true, strokes: [
      [Offset(0.04, 0.78), Offset(0.14, 0.48), Offset(0.14, 0.84), Offset(0.24, 0.78)],
      [Offset(0.14, 0.28), Offset(0.16, 0.30)],
    ]),
    'j': const _GlyphSpec(advance: 0.30, connectable: true, strokes: [
      [Offset(0.04, 0.76), Offset(0.18, 0.48), Offset(0.18, 0.98), Offset(0.08, 1.02), Offset(0.08, 0.90), Offset(0.28, 0.76)],
      [Offset(0.18, 0.28), Offset(0.20, 0.30)],
    ]),
    'k': const _GlyphSpec(advance: 0.46, connectable: true, strokes: [
      [Offset(0.04, 0.76), Offset(0.26, 0.24), Offset(0.20, 0.12), Offset(0.14, 0.22), Offset(0.14, 0.84), Offset(0.22, 0.58), Offset(0.38, 0.48), Offset(0.38, 0.58), Offset(0.20, 0.66), Offset(0.38, 0.84), Offset(0.46, 0.78)],
    ]),
    'l': const _GlyphSpec(advance: 0.30, connectable: true, strokes: [
      [Offset(0.04, 0.76), Offset(0.24, 0.24), Offset(0.20, 0.12), Offset(0.12, 0.22), Offset(0.12, 0.80), Offset(0.28, 0.78)],
    ]),
    'm': const _GlyphSpec(advance: 0.72, connectable: true, strokes: [
      [Offset(0.04, 0.78), Offset(0.12, 0.48), Offset(0.12, 0.84), Offset(0.16, 0.54), Offset(0.28, 0.46), Offset(0.36, 0.58), Offset(0.36, 0.84), Offset(0.40, 0.54), Offset(0.54, 0.46), Offset(0.62, 0.58), Offset(0.62, 0.84), Offset(0.70, 0.78)],
    ]),
    'n': const _GlyphSpec(advance: 0.50, connectable: true, strokes: [
      [Offset(0.04, 0.78), Offset(0.14, 0.48), Offset(0.14, 0.84), Offset(0.18, 0.54), Offset(0.34, 0.46), Offset(0.42, 0.58), Offset(0.42, 0.84), Offset(0.50, 0.78)],
    ]),
    'o': const _GlyphSpec(advance: 0.46, connectable: true, strokes: [
      [Offset(0.06, 0.76), Offset(0.26, 0.46), Offset(0.14, 0.56), Offset(0.14, 0.78), Offset(0.28, 0.84), Offset(0.40, 0.72), Offset(0.38, 0.50), Offset(0.26, 0.46), Offset(0.46, 0.56)],
    ]),
    'p': const _GlyphSpec(advance: 0.48, connectable: true, strokes: [
      [Offset(0.04, 0.76), Offset(0.16, 0.46), Offset(0.16, 1.02), Offset(0.16, 0.56), Offset(0.34, 0.46), Offset(0.42, 0.62), Offset(0.34, 0.82), Offset(0.18, 0.80), Offset(0.48, 0.76)],
    ]),
    'q': const _GlyphSpec(advance: 0.48, connectable: true, strokes: [
      [Offset(0.06, 0.76), Offset(0.28, 0.46), Offset(0.40, 0.48), Offset(0.18, 0.48), Offset(0.12, 0.68), Offset(0.28, 0.82), Offset(0.40, 0.62), Offset(0.40, 1.02), Offset(0.48, 0.76)],
    ]),
    'r': const _GlyphSpec(advance: 0.40, connectable: true, strokes: [
      [Offset(0.04, 0.78), Offset(0.14, 0.48), Offset(0.28, 0.48), Offset(0.30, 0.82), Offset(0.40, 0.78)],
    ]),
    's': const _GlyphSpec(advance: 0.42, connectable: true, strokes: [
      [Offset(0.04, 0.78), Offset(0.24, 0.46), Offset(0.34, 0.68), Offset(0.24, 0.84), Offset(0.14, 0.78), Offset(0.42, 0.76)],
    ]),
    't': const _GlyphSpec(advance: 0.34, connectable: true, strokes: [
      [Offset(0.04, 0.78), Offset(0.18, 0.22), Offset(0.18, 0.80), Offset(0.32, 0.78)],
      [Offset(0.06, 0.46), Offset(0.32, 0.44)],
    ]),
    'u': const _GlyphSpec(advance: 0.48, connectable: true, strokes: [
      [Offset(0.04, 0.76), Offset(0.14, 0.48), Offset(0.14, 0.78), Offset(0.26, 0.84), Offset(0.38, 0.66), Offset(0.38, 0.48), Offset(0.38, 0.82), Offset(0.48, 0.78)],
    ]),
    'v': const _GlyphSpec(advance: 0.44, connectable: true, strokes: [
      [Offset(0.04, 0.76), Offset(0.12, 0.48), Offset(0.24, 0.84), Offset(0.36, 0.48), Offset(0.44, 0.56)],
    ]),
    'w': const _GlyphSpec(advance: 0.64, connectable: true, strokes: [
      [Offset(0.04, 0.76), Offset(0.12, 0.48), Offset(0.20, 0.84), Offset(0.32, 0.54), Offset(0.44, 0.84), Offset(0.54, 0.48), Offset(0.64, 0.56)],
    ]),
    'x': const _GlyphSpec(advance: 0.44, connectable: true, strokes: [
      [Offset(0.04, 0.76), Offset(0.16, 0.50), Offset(0.36, 0.84), Offset(0.44, 0.78)],
      [Offset(0.36, 0.50), Offset(0.14, 0.84)],
    ]),
    'y': const _GlyphSpec(advance: 0.48, connectable: true, strokes: [
      [Offset(0.04, 0.76), Offset(0.14, 0.48), Offset(0.16, 0.78), Offset(0.28, 0.82), Offset(0.40, 0.48), Offset(0.40, 0.98), Offset(0.26, 1.02), Offset(0.20, 0.90), Offset(0.48, 0.76)],
    ]),
    'z': const _GlyphSpec(advance: 0.44, connectable: true, strokes: [
      [Offset(0.04, 0.76), Offset(0.14, 0.48), Offset(0.36, 0.48), Offset(0.16, 0.82), Offset(0.36, 0.82), Offset(0.44, 0.76)],
    ]),
  };

  static final Map<String, _GlyphSpec> _baseGlyphs = {
    // Uppercase A-Z
    'A': const _GlyphSpec(advance: 0.58, strokes: [
      [Offset(0.06, 0.86), Offset(0.29, 0.14), Offset(0.52, 0.86)],
      [Offset(0.14, 0.60), Offset(0.44, 0.60)],
    ]),
    'B': const _GlyphSpec(advance: 0.54, strokes: [
      [Offset(0.10, 0.14), Offset(0.10, 0.86)],
      [Offset(0.10, 0.14), Offset(0.38, 0.16), Offset(0.44, 0.32), Offset(0.34, 0.48), Offset(0.10, 0.48), Offset(0.40, 0.52), Offset(0.46, 0.70), Offset(0.36, 0.86), Offset(0.10, 0.86)],
    ]),
    'C': const _GlyphSpec(advance: 0.54, strokes: [
      [Offset(0.48, 0.24), Offset(0.32, 0.14), Offset(0.14, 0.28), Offset(0.10, 0.52), Offset(0.16, 0.76), Offset(0.34, 0.86), Offset(0.48, 0.76)],
    ]),
    'D': const _GlyphSpec(advance: 0.56, strokes: [
      [Offset(0.10, 0.14), Offset(0.10, 0.86)],
      [Offset(0.10, 0.14), Offset(0.36, 0.18), Offset(0.48, 0.50), Offset(0.36, 0.82), Offset(0.10, 0.86)],
    ]),
    'E': const _GlyphSpec(advance: 0.50, strokes: [
      [Offset(0.44, 0.14), Offset(0.10, 0.14), Offset(0.10, 0.86), Offset(0.44, 0.86)],
      [Offset(0.10, 0.48), Offset(0.38, 0.48)],
    ]),
    'F': const _GlyphSpec(advance: 0.48, strokes: [
      [Offset(0.44, 0.14), Offset(0.10, 0.14), Offset(0.10, 0.86)],
      [Offset(0.10, 0.48), Offset(0.38, 0.48)],
    ]),
    'G': const _GlyphSpec(advance: 0.56, strokes: [
      [Offset(0.48, 0.24), Offset(0.32, 0.14), Offset(0.14, 0.28), Offset(0.10, 0.56), Offset(0.18, 0.80), Offset(0.38, 0.86), Offset(0.48, 0.72), Offset(0.48, 0.52), Offset(0.30, 0.52)],
    ]),
    'H': const _GlyphSpec(advance: 0.56, strokes: [
      [Offset(0.10, 0.14), Offset(0.10, 0.86)],
      [Offset(0.46, 0.14), Offset(0.46, 0.86)],
      [Offset(0.10, 0.48), Offset(0.46, 0.48)],
    ]),
    'I': const _GlyphSpec(advance: 0.30, strokes: [
      [Offset(0.06, 0.14), Offset(0.24, 0.14)],
      [Offset(0.15, 0.14), Offset(0.15, 0.86)],
      [Offset(0.06, 0.86), Offset(0.24, 0.86)],
    ]),
    'J': const _GlyphSpec(advance: 0.44, strokes: [
      [Offset(0.36, 0.14), Offset(0.36, 0.68), Offset(0.24, 0.86), Offset(0.08, 0.76)],
    ]),
    'K': const _GlyphSpec(advance: 0.54, strokes: [
      [Offset(0.10, 0.14), Offset(0.10, 0.86)],
      [Offset(0.46, 0.14), Offset(0.12, 0.52), Offset(0.48, 0.86)],
    ]),
    'L': const _GlyphSpec(advance: 0.48, strokes: [
      [Offset(0.10, 0.14), Offset(0.10, 0.86), Offset(0.44, 0.86)],
    ]),
    'M': const _GlyphSpec(advance: 0.68, strokes: [
      [Offset(0.08, 0.86), Offset(0.10, 0.14), Offset(0.34, 0.56), Offset(0.58, 0.14), Offset(0.60, 0.86)],
    ]),
    'N': const _GlyphSpec(advance: 0.56, strokes: [
      [Offset(0.10, 0.86), Offset(0.10, 0.14), Offset(0.46, 0.86), Offset(0.46, 0.14)],
    ]),
    'O': const _GlyphSpec(advance: 0.58, strokes: [
      [Offset(0.29, 0.14), Offset(0.12, 0.30), Offset(0.10, 0.58), Offset(0.22, 0.84), Offset(0.38, 0.84), Offset(0.48, 0.58), Offset(0.46, 0.30), Offset(0.29, 0.14)],
    ]),
    'P': const _GlyphSpec(advance: 0.52, strokes: [
      [Offset(0.10, 0.14), Offset(0.10, 0.86)],
      [Offset(0.10, 0.14), Offset(0.38, 0.16), Offset(0.46, 0.32), Offset(0.36, 0.50), Offset(0.10, 0.50)],
    ]),
    'Q': const _GlyphSpec(advance: 0.58, strokes: [
      [Offset(0.29, 0.14), Offset(0.12, 0.30), Offset(0.10, 0.58), Offset(0.22, 0.84), Offset(0.38, 0.84), Offset(0.48, 0.58), Offset(0.46, 0.30), Offset(0.29, 0.14)],
      [Offset(0.34, 0.68), Offset(0.52, 0.88)],
    ]),
    'R': const _GlyphSpec(advance: 0.54, strokes: [
      [Offset(0.10, 0.14), Offset(0.10, 0.86)],
      [Offset(0.10, 0.14), Offset(0.38, 0.16), Offset(0.44, 0.32), Offset(0.34, 0.48), Offset(0.10, 0.48), Offset(0.46, 0.86)],
    ]),
    'S': const _GlyphSpec(advance: 0.50, strokes: [
      [Offset(0.44, 0.22), Offset(0.28, 0.14), Offset(0.12, 0.26), Offset(0.18, 0.44), Offset(0.40, 0.54), Offset(0.44, 0.74), Offset(0.26, 0.86), Offset(0.10, 0.78)],
    ]),
    'T': const _GlyphSpec(advance: 0.52, strokes: [
      [Offset(0.06, 0.14), Offset(0.46, 0.14)],
      [Offset(0.26, 0.14), Offset(0.26, 0.86)],
    ]),
    'U': const _GlyphSpec(advance: 0.56, strokes: [
      [Offset(0.10, 0.14), Offset(0.10, 0.66), Offset(0.22, 0.84), Offset(0.36, 0.84), Offset(0.46, 0.66), Offset(0.46, 0.14)],
    ]),
    'V': const _GlyphSpec(advance: 0.54, strokes: [
      [Offset(0.08, 0.14), Offset(0.27, 0.86), Offset(0.46, 0.14)],
    ]),
    'W': const _GlyphSpec(advance: 0.70, strokes: [
      [Offset(0.06, 0.14), Offset(0.20, 0.86), Offset(0.35, 0.42), Offset(0.50, 0.86), Offset(0.64, 0.14)],
    ]),
    'X': const _GlyphSpec(advance: 0.52, strokes: [
      [Offset(0.08, 0.14), Offset(0.44, 0.86)],
      [Offset(0.44, 0.14), Offset(0.08, 0.86)],
    ]),
    'Y': const _GlyphSpec(advance: 0.52, strokes: [
      [Offset(0.08, 0.14), Offset(0.26, 0.50), Offset(0.44, 0.14)],
      [Offset(0.26, 0.50), Offset(0.26, 0.86)],
    ]),
    'Z': const _GlyphSpec(advance: 0.52, strokes: [
      [Offset(0.08, 0.14), Offset(0.44, 0.14), Offset(0.08, 0.86), Offset(0.44, 0.86)],
    ]),

    // Lowercase a-z (Clean Print)
    'a': const _GlyphSpec(advance: 0.46, strokes: [
      [Offset(0.38, 0.46), Offset(0.24, 0.42), Offset(0.10, 0.54), Offset(0.12, 0.78), Offset(0.28, 0.86), Offset(0.38, 0.70), Offset(0.38, 0.42), Offset(0.40, 0.86)],
    ]),
    'b': const _GlyphSpec(advance: 0.46, strokes: [
      [Offset(0.10, 0.14), Offset(0.10, 0.86), Offset(0.30, 0.86), Offset(0.40, 0.70), Offset(0.32, 0.48), Offset(0.10, 0.54)],
    ]),
    'c': const _GlyphSpec(advance: 0.42, strokes: [
      [Offset(0.38, 0.48), Offset(0.24, 0.42), Offset(0.10, 0.56), Offset(0.14, 0.80), Offset(0.38, 0.82)],
    ]),
    'd': const _GlyphSpec(advance: 0.46, strokes: [
      [Offset(0.38, 0.54), Offset(0.22, 0.44), Offset(0.10, 0.62), Offset(0.16, 0.84), Offset(0.38, 0.78), Offset(0.38, 0.14), Offset(0.38, 0.86)],
    ]),
    'e': const _GlyphSpec(advance: 0.44, strokes: [
      [Offset(0.12, 0.62), Offset(0.38, 0.60), Offset(0.34, 0.44), Offset(0.20, 0.42), Offset(0.10, 0.58), Offset(0.16, 0.82), Offset(0.38, 0.82)],
    ]),
    'f': const _GlyphSpec(advance: 0.34, strokes: [
      [Offset(0.30, 0.20), Offset(0.22, 0.14), Offset(0.16, 0.24), Offset(0.16, 0.86)],
      [Offset(0.06, 0.46), Offset(0.28, 0.46)],
    ]),
    'g': const _GlyphSpec(advance: 0.46, strokes: [
      [Offset(0.38, 0.46), Offset(0.22, 0.42), Offset(0.10, 0.56), Offset(0.18, 0.74), Offset(0.38, 0.68), Offset(0.38, 0.46), Offset(0.38, 0.96), Offset(0.22, 1.04), Offset(0.10, 0.96)],
    ]),
    'h': const _GlyphSpec(advance: 0.46, strokes: [
      [Offset(0.10, 0.14), Offset(0.10, 0.86), Offset(0.14, 0.54), Offset(0.28, 0.44), Offset(0.38, 0.56), Offset(0.38, 0.86)],
    ]),
    'i': const _GlyphSpec(advance: 0.22, strokes: [
      [Offset(0.11, 0.46), Offset(0.11, 0.86)],
      [Offset(0.11, 0.28), Offset(0.12, 0.30)],
    ]),
    'j': const _GlyphSpec(advance: 0.26, strokes: [
      [Offset(0.16, 0.46), Offset(0.16, 0.96), Offset(0.06, 1.02)],
      [Offset(0.16, 0.28), Offset(0.17, 0.30)],
    ]),
    'k': const _GlyphSpec(advance: 0.42, strokes: [
      [Offset(0.10, 0.14), Offset(0.10, 0.86)],
      [Offset(0.36, 0.46), Offset(0.12, 0.66), Offset(0.38, 0.86)],
    ]),
    'l': const _GlyphSpec(advance: 0.22, strokes: [
      [Offset(0.11, 0.14), Offset(0.11, 0.84), Offset(0.18, 0.86)],
    ]),
    'm': const _GlyphSpec(advance: 0.66, strokes: [
      [Offset(0.08, 0.86), Offset(0.10, 0.46), Offset(0.24, 0.44), Offset(0.33, 0.86), Offset(0.36, 0.46), Offset(0.50, 0.44), Offset(0.58, 0.86)],
    ]),
    'n': const _GlyphSpec(advance: 0.46, strokes: [
      [Offset(0.10, 0.86), Offset(0.10, 0.46), Offset(0.26, 0.44), Offset(0.38, 0.54), Offset(0.38, 0.86)],
    ]),
    'o': const _GlyphSpec(advance: 0.44, strokes: [
      [Offset(0.22, 0.44), Offset(0.10, 0.56), Offset(0.12, 0.78), Offset(0.24, 0.86), Offset(0.36, 0.72), Offset(0.34, 0.50), Offset(0.22, 0.44)],
    ]),
    'p': const _GlyphSpec(advance: 0.46, strokes: [
      [Offset(0.10, 0.44), Offset(0.10, 1.04), Offset(0.10, 0.52), Offset(0.30, 0.44), Offset(0.40, 0.58), Offset(0.30, 0.78), Offset(0.10, 0.76)],
    ]),
    'q': const _GlyphSpec(advance: 0.46, strokes: [
      [Offset(0.38, 0.48), Offset(0.20, 0.44), Offset(0.10, 0.60), Offset(0.18, 0.78), Offset(0.38, 0.72), Offset(0.38, 1.04)],
    ]),
    'r': const _GlyphSpec(advance: 0.36, strokes: [
      [Offset(0.10, 0.86), Offset(0.10, 0.46), Offset(0.20, 0.48), Offset(0.32, 0.44)],
    ]),
    's': const _GlyphSpec(advance: 0.40, strokes: [
      [Offset(0.34, 0.48), Offset(0.20, 0.44), Offset(0.10, 0.52), Offset(0.18, 0.62), Offset(0.34, 0.70), Offset(0.30, 0.84), Offset(0.12, 0.82)],
    ]),
    't': const _GlyphSpec(advance: 0.32, strokes: [
      [Offset(0.16, 0.20), Offset(0.16, 0.84), Offset(0.26, 0.86)],
      [Offset(0.06, 0.46), Offset(0.26, 0.46)],
    ]),
    'u': const _GlyphSpec(advance: 0.46, strokes: [
      [Offset(0.10, 0.46), Offset(0.10, 0.78), Offset(0.24, 0.86), Offset(0.38, 0.72), Offset(0.38, 0.46), Offset(0.40, 0.86)],
    ]),
    'v': const _GlyphSpec(advance: 0.42, strokes: [
      [Offset(0.08, 0.46), Offset(0.21, 0.86), Offset(0.34, 0.46)],
    ]),
    'w': const _GlyphSpec(advance: 0.58, strokes: [
      [Offset(0.06, 0.46), Offset(0.16, 0.86), Offset(0.29, 0.58), Offset(0.42, 0.86), Offset(0.52, 0.46)],
    ]),
    'x': const _GlyphSpec(advance: 0.42, strokes: [
      [Offset(0.08, 0.46), Offset(0.34, 0.86)],
      [Offset(0.34, 0.46), Offset(0.08, 0.86)],
    ]),
    'y': const _GlyphSpec(advance: 0.44, strokes: [
      [Offset(0.08, 0.46), Offset(0.22, 0.78)],
      [Offset(0.36, 0.46), Offset(0.14, 1.04)],
    ]),
    'z': const _GlyphSpec(advance: 0.42, strokes: [
      [Offset(0.08, 0.48), Offset(0.34, 0.48), Offset(0.08, 0.86), Offset(0.34, 0.86)],
    ]),

    // Digits 0-9
    '0': const _GlyphSpec(advance: 0.50, strokes: [
      [Offset(0.25, 0.14), Offset(0.12, 0.34), Offset(0.12, 0.68), Offset(0.25, 0.86), Offset(0.38, 0.68), Offset(0.38, 0.34), Offset(0.25, 0.14)],
    ]),
    '1': const _GlyphSpec(advance: 0.34, strokes: [
      [Offset(0.10, 0.28), Offset(0.20, 0.14), Offset(0.20, 0.86)],
    ]),
    '2': const _GlyphSpec(advance: 0.48, strokes: [
      [Offset(0.10, 0.28), Offset(0.24, 0.14), Offset(0.38, 0.26), Offset(0.34, 0.48), Offset(0.10, 0.86), Offset(0.42, 0.86)],
    ]),
    '3': const _GlyphSpec(advance: 0.48, strokes: [
      [Offset(0.10, 0.22), Offset(0.28, 0.14), Offset(0.38, 0.28), Offset(0.22, 0.48), Offset(0.40, 0.64), Offset(0.34, 0.86), Offset(0.10, 0.80)],
    ]),
    '4': const _GlyphSpec(advance: 0.50, strokes: [
      [Offset(0.16, 0.14), Offset(0.08, 0.58), Offset(0.44, 0.58)],
      [Offset(0.34, 0.14), Offset(0.34, 0.86)],
    ]),
    '5': const _GlyphSpec(advance: 0.48, strokes: [
      [Offset(0.40, 0.14), Offset(0.12, 0.14), Offset(0.12, 0.46), Offset(0.34, 0.48), Offset(0.40, 0.72), Offset(0.26, 0.86), Offset(0.10, 0.78)],
    ]),
    '6': const _GlyphSpec(advance: 0.48, strokes: [
      [Offset(0.36, 0.14), Offset(0.16, 0.34), Offset(0.10, 0.66), Offset(0.24, 0.86), Offset(0.40, 0.72), Offset(0.34, 0.52), Offset(0.14, 0.56)],
    ]),
    '7': const _GlyphSpec(advance: 0.48, strokes: [
      [Offset(0.08, 0.14), Offset(0.42, 0.14), Offset(0.20, 0.86)],
    ]),
    '8': const _GlyphSpec(advance: 0.48, strokes: [
      [Offset(0.24, 0.14), Offset(0.12, 0.28), Offset(0.24, 0.48), Offset(0.38, 0.70), Offset(0.24, 0.86), Offset(0.10, 0.70), Offset(0.24, 0.48), Offset(0.36, 0.28), Offset(0.24, 0.14)],
    ]),
    '9': const _GlyphSpec(advance: 0.48, strokes: [
      [Offset(0.38, 0.34), Offset(0.24, 0.14), Offset(0.10, 0.30), Offset(0.18, 0.52), Offset(0.38, 0.44), Offset(0.38, 0.86)],
    ]),

    // Punctuation
    '.': const _GlyphSpec(advance: 0.18, strokes: [
      [Offset(0.08, 0.82), Offset(0.10, 0.86)],
    ]),
    ',': const _GlyphSpec(advance: 0.18, strokes: [
      [Offset(0.10, 0.80), Offset(0.06, 0.94)],
    ]),
    '!': const _GlyphSpec(advance: 0.20, strokes: [
      [Offset(0.10, 0.14), Offset(0.10, 0.66)],
      [Offset(0.10, 0.82), Offset(0.10, 0.86)],
    ]),
    '?': const _GlyphSpec(advance: 0.42, strokes: [
      [Offset(0.10, 0.26), Offset(0.22, 0.14), Offset(0.34, 0.26), Offset(0.20, 0.54), Offset(0.20, 0.66)],
      [Offset(0.20, 0.82), Offset(0.20, 0.86)],
    ]),
    ':': const _GlyphSpec(advance: 0.18, strokes: [
      [Offset(0.09, 0.46), Offset(0.09, 0.50)],
      [Offset(0.09, 0.82), Offset(0.09, 0.86)],
    ]),
    ';': const _GlyphSpec(advance: 0.18, strokes: [
      [Offset(0.09, 0.46), Offset(0.09, 0.50)],
      [Offset(0.10, 0.80), Offset(0.06, 0.94)],
    ]),
    '-': const _GlyphSpec(advance: 0.34, strokes: [
      [Offset(0.06, 0.56), Offset(0.28, 0.56)],
    ]),
    '+': const _GlyphSpec(advance: 0.44, strokes: [
      [Offset(0.22, 0.34), Offset(0.22, 0.78)],
      [Offset(0.06, 0.56), Offset(0.38, 0.56)],
    ]),
    '=': const _GlyphSpec(advance: 0.44, strokes: [
      [Offset(0.06, 0.46), Offset(0.38, 0.46)],
      [Offset(0.06, 0.64), Offset(0.38, 0.64)],
    ]),
    '/': const _GlyphSpec(advance: 0.34, strokes: [
      [Offset(0.28, 0.16), Offset(0.06, 0.86)],
    ]),
    '(': const _GlyphSpec(advance: 0.26, strokes: [
      [Offset(0.20, 0.14), Offset(0.10, 0.48), Offset(0.20, 0.86)],
    ]),
    ')': const _GlyphSpec(advance: 0.26, strokes: [
      [Offset(0.06, 0.14), Offset(0.16, 0.48), Offset(0.06, 0.86)],
    ]),
    '\'': const _GlyphSpec(advance: 0.18, strokes: [
      [Offset(0.09, 0.14), Offset(0.07, 0.32)],
    ]),
    '"': const _GlyphSpec(advance: 0.28, strokes: [
      [Offset(0.08, 0.14), Offset(0.06, 0.32)],
      [Offset(0.20, 0.14), Offset(0.18, 0.32)],
    ]),
    '−': const _GlyphSpec(advance: 0.38, strokes: [
      [Offset(0.06, 0.56), Offset(0.32, 0.56)],
    ]),
    '×': const _GlyphSpec(advance: 0.42, strokes: [
      [Offset(0.08, 0.40), Offset(0.34, 0.72)],
      [Offset(0.34, 0.40), Offset(0.08, 0.72)],
    ]),
    '÷': const _GlyphSpec(advance: 0.44, strokes: [
      [Offset(0.06, 0.56), Offset(0.38, 0.56)],
      [Offset(0.21, 0.34), Offset(0.23, 0.36)],
      [Offset(0.21, 0.76), Offset(0.23, 0.78)],
    ]),
    '√': const _GlyphSpec(advance: 0.48, strokes: [
      [Offset(0.06, 0.60), Offset(0.16, 0.86), Offset(0.30, 0.20), Offset(0.44, 0.20)],
    ]),
    '^': const _GlyphSpec(advance: 0.36, strokes: [
      [Offset(0.06, 0.40), Offset(0.18, 0.18), Offset(0.30, 0.40)],
    ]),
    '<': const _GlyphSpec(advance: 0.40, strokes: [
      [Offset(0.34, 0.34), Offset(0.08, 0.56), Offset(0.34, 0.78)],
    ]),
    '>': const _GlyphSpec(advance: 0.40, strokes: [
      [Offset(0.08, 0.34), Offset(0.34, 0.56), Offset(0.08, 0.78)],
    ]),
    '&': const _GlyphSpec(advance: 0.52, strokes: [
      [Offset(0.44, 0.84), Offset(0.14, 0.34), Offset(0.20, 0.16), Offset(0.34, 0.18), Offset(0.34, 0.34), Offset(0.10, 0.64), Offset(0.18, 0.84), Offset(0.36, 0.80), Offset(0.46, 0.54)],
    ]),
    '%': const _GlyphSpec(advance: 0.56, strokes: [
      [Offset(0.46, 0.16), Offset(0.10, 0.86)],
      [Offset(0.16, 0.18), Offset(0.08, 0.28), Offset(0.16, 0.38), Offset(0.24, 0.28), Offset(0.16, 0.18)],
      [Offset(0.40, 0.64), Offset(0.32, 0.74), Offset(0.40, 0.84), Offset(0.48, 0.74), Offset(0.40, 0.64)],
    ]),
    '\$': const _GlyphSpec(advance: 0.48, strokes: [
      [Offset(0.40, 0.24), Offset(0.24, 0.18), Offset(0.10, 0.30), Offset(0.16, 0.48), Offset(0.38, 0.56), Offset(0.40, 0.74), Offset(0.24, 0.84), Offset(0.08, 0.74)],
      [Offset(0.25, 0.08), Offset(0.25, 0.92)],
    ]),
    '#': const _GlyphSpec(advance: 0.52, strokes: [
      [Offset(0.20, 0.16), Offset(0.14, 0.84)],
      [Offset(0.38, 0.16), Offset(0.32, 0.84)],
      [Offset(0.06, 0.40), Offset(0.46, 0.40)],
      [Offset(0.04, 0.64), Offset(0.44, 0.64)],
    ]),
    '@': const _GlyphSpec(advance: 0.62, strokes: [
      [Offset(0.42, 0.42), Offset(0.30, 0.38), Offset(0.20, 0.50), Offset(0.24, 0.66), Offset(0.38, 0.64), Offset(0.42, 0.42), Offset(0.44, 0.66), Offset(0.54, 0.58), Offset(0.54, 0.32), Offset(0.38, 0.18), Offset(0.16, 0.26), Offset(0.08, 0.52), Offset(0.18, 0.80), Offset(0.44, 0.86)],
    ]),
    '_': const _GlyphSpec(advance: 0.44, strokes: [
      [Offset(0.04, 0.90), Offset(0.40, 0.90)],
    ]),
    '*': const _GlyphSpec(advance: 0.38, strokes: [
      [Offset(0.19, 0.20), Offset(0.19, 0.52)],
      [Offset(0.06, 0.28), Offset(0.32, 0.44)],
      [Offset(0.32, 0.28), Offset(0.06, 0.44)],
    ]),
    '~': const _GlyphSpec(advance: 0.44, strokes: [
      [Offset(0.06, 0.58), Offset(0.16, 0.46), Offset(0.28, 0.60), Offset(0.38, 0.48)],
    ]),
    '[': const _GlyphSpec(advance: 0.26, strokes: [
      [Offset(0.20, 0.14), Offset(0.08, 0.14), Offset(0.08, 0.86), Offset(0.20, 0.86)],
    ]),
    ']': const _GlyphSpec(advance: 0.26, strokes: [
      [Offset(0.06, 0.14), Offset(0.18, 0.14), Offset(0.18, 0.86), Offset(0.06, 0.86)],
    ]),
    '{': const _GlyphSpec(advance: 0.28, strokes: [
      [Offset(0.22, 0.14), Offset(0.14, 0.20), Offset(0.14, 0.44), Offset(0.06, 0.50), Offset(0.14, 0.56), Offset(0.14, 0.80), Offset(0.22, 0.86)],
    ]),
    '}': const _GlyphSpec(advance: 0.28, strokes: [
      [Offset(0.06, 0.14), Offset(0.14, 0.20), Offset(0.14, 0.44), Offset(0.22, 0.50), Offset(0.14, 0.56), Offset(0.14, 0.80), Offset(0.06, 0.86)],
    ]),
    '\\': const _GlyphSpec(advance: 0.34, strokes: [
      [Offset(0.06, 0.16), Offset(0.28, 0.86)],
    ]),
    '|': const _GlyphSpec(advance: 0.20, strokes: [
      [Offset(0.10, 0.12), Offset(0.10, 0.88)],
    ]),
  };
}

class _GlyphSpec {
  const _GlyphSpec({
    required this.advance,
    required this.strokes,
    this.connectable = false,
  });

  final double advance;
  final List<List<Offset>> strokes;
  final bool connectable;
}
