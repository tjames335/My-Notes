import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:crypto/crypto.dart';

import '../models/enums.dart';
import '../models/ink_models.dart';

part 'letter_case.dart';

/// Pure-Dart offline stroke-based handwriting recognizer supporting multiple
/// handwriting styles (print, cursive/joined splitting, forward/backward slant,
/// single-stroke & multi-stroke characters, and digits).
///
/// Used directly on platforms without ML Kit.
class HandwritingRecognizer {
  HandwritingRecognizer._();

  static const int _gridSize = 16;

  static List<InkStroke> filterInkStrokes(List<InkStroke> strokes) {
    return strokes
        .where((s) =>
            s.tool != PenToolType.highlighter &&
            s.tool != PenToolType.laser &&
            s.points.isNotEmpty)
        .toList();
  }

  static Rect boundsOfStrokes(List<InkStroke> strokes) {
    double minX = double.infinity;
    double minY = double.infinity;
    double maxX = double.negativeInfinity;
    double maxY = double.negativeInfinity;
    for (final s in strokes) {
      for (final p in s.points) {
        if (p.x < minX) minX = p.x;
        if (p.y < minY) minY = p.y;
        if (p.x > maxX) maxX = p.x;
        if (p.y > maxY) maxY = p.y;
      }
    }
    if (!minX.isFinite) return Rect.zero;
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  /// Groups handwritten strokes into top-to-bottom horizontal text lines.
  static List<List<InkStroke>> segmentLines(List<InkStroke> rawStrokes) {
    final strokes = filterInkStrokes(rawStrokes);
    if (strokes.isEmpty) return const [];

    final items = strokes.map((s) {
      final b = boundsOfStrokes([s]);
      return _StrokeWithBounds(s, b);
    }).toList();

    // Estimate typical character height (ignoring tiny dots/dashes).
    final heights = items
        .map((e) => e.bounds.height)
        .where((h) => h >= 10.0)
        .toList()
      ..sort();
    final medianH =
        heights.isEmpty ? 28.0 : heights[heights.length ~/ 2].clamp(14.0, 120.0);

    // Sort top-to-bottom first, then cluster into lines.
    items.sort((a, b) => a.bounds.center.dy.compareTo(b.bounds.center.dy));

    final lines = <List<_StrokeWithBounds>>[];
    final lineBounds = <Rect>[];

    for (final item in items) {
      int bestLine = -1;
      double bestScore = double.infinity;
      for (int i = 0; i < lines.length; i++) {
        final lb = lineBounds[i];
        final overlapY = math.min(lb.bottom, item.bounds.bottom) -
            math.max(lb.top, item.bounds.top);
        final minH = math.max(1.0, math.min(lb.height, item.bounds.height));
        final cyDist = (lb.center.dy - item.bounds.center.dy).abs();

        final sameLine = overlapY > minH * 0.2 ||
            cyDist <= math.max(16.0, medianH * 0.55);
        if (sameLine && cyDist < bestScore) {
          bestScore = cyDist;
          bestLine = i;
        }
      }

      if (bestLine >= 0) {
        lines[bestLine].add(item);
        lineBounds[bestLine] = lineBounds[bestLine].expandToInclude(item.bounds);
      } else {
        lines.add([item]);
        lineBounds.add(item.bounds);
      }
    }

    // Sort lines top-to-bottom, and strokes within each line left-to-right.
    final indexed = List.generate(lines.length, (i) => i);
    indexed.sort((a, b) => lineBounds[a].top.compareTo(lineBounds[b].top));

    // Attach orphaned small dots/marks (e.g. i/j dots) to the nearest line below.
    if (lines.length >= 2) {
      for (final idx in List<int>.from(indexed)) {
        if (lines[idx].length > 2) continue;
        final mb = lineBounds[idx];
        if (mb.height > medianH * 0.35 || mb.width > medianH * 0.45) continue;
        int targetLine = -1;
        double bestGap = double.infinity;
        for (int j = 0; j < lines.length; j++) {
          if (j == idx || lines[j].isEmpty) continue;
          final lb = lineBounds[j];
          if (lb.height <= mb.height * 1.6) continue;
          if (mb.right < lb.left - lb.height * 0.25 ||
              mb.left > lb.right + lb.height * 0.25) {
            continue;
          }
          final gap = math.max(mb.top - lb.bottom, lb.top - mb.bottom);
          if (gap >= -lb.height * 0.2 &&
              gap <= lb.height * 0.9 &&
              gap < bestGap) {
            bestGap = gap;
            targetLine = j;
          }
        }
        if (targetLine >= 0) {
          lines[targetLine].addAll(lines[idx]);
          lineBounds[targetLine] = lineBounds[targetLine].expandToInclude(mb);
          lines[idx].clear();
        }
      }
    }

    return [
      for (final idx in indexed)
        if (lines[idx].isNotEmpty)
          (lines[idx]
                ..sort((a, b) => a.bounds.left.compareTo(b.bounds.left)))
              .map((e) => e.stroke)
              .toList(),
    ];
  }

  static String recognizeStrokes(List<InkStroke> strokes) {
    final lines = segmentLines(strokes);
    if (lines.isEmpty) return '';
    final out = <String>[];
    for (final line in lines) {
      final text = recognizeLine(line);
      if (text.trim().isNotEmpty) {
        out.add(text.trim());
      }
    }
    return out.join('\n');
  }

  static String recognizeLine(List<InkStroke> lineStrokes) {
    final strokes = filterInkStrokes(lineStrokes);
    if (strokes.isEmpty) return '';

    final lineRect = boundsOfStrokes(strokes);
    final lineH = math.max(16.0, lineRect.height);

    // 1. Split overly wide cursive/connected strokes into candidate sub-strokes.
    final expanded = <_StrokeWithBounds>[];
    for (final s in strokes) {
      final b = boundsOfStrokes([s]);
      if (b.width > lineH * 1.45 && s.points.length >= 16) {
        final parts = _splitCursiveStroke(s, lineH);
        for (final part in parts) {
          expanded.add(_StrokeWithBounds(part, boundsOfStrokes([part])));
        }
      } else {
        expanded.add(_StrokeWithBounds(s, b));
      }
    }

    expanded.sort((a, b) => a.bounds.left.compareTo(b.bounds.left));

    // 2. Group overlapping / multi-stroke characters (e.g., t, i, j, A, E, H, K, 4).
    final glyphs = <List<_StrokeWithBounds>>[];
    final glyphRects = <Rect>[];
    final touchPadX = math.max(4.0, lineH * 0.14);

    for (final item in expanded) {
      if (glyphs.isEmpty) {
        glyphs.add([item]);
        glyphRects.add(item.bounds);
        continue;
      }

      final prevRect = glyphRects.last;
      final paddedPrevLeft = prevRect.left - touchPadX * 0.5;
      final paddedPrevRight = prevRect.right + touchPadX * 0.5;
      final paddedItemLeft = item.bounds.left - touchPadX * 0.5;
      final paddedItemRight = item.bounds.right + touchPadX * 0.5;

      final overlapX = math.min(prevRect.right, item.bounds.right) -
          math.max(prevRect.left, item.bounds.left);
      final paddedOverlapX = math.min(paddedPrevRight, paddedItemRight) -
          math.max(paddedPrevLeft, paddedItemLeft);
      final minW = math.max(1.0, math.min(prevRect.width, item.bounds.width));

      final isSmallDotAbove = item.bounds.width < lineH * 0.32 &&
          item.bounds.height < lineH * 0.32 &&
          item.bounds.bottom <= prevRect.top + prevRect.height * 0.45 &&
          (item.bounds.center.dx - prevRect.center.dx).abs() < lineH * 0.45;

      final isCrossbar = item.bounds.height < lineH * 0.3 &&
          paddedOverlapX > 0 &&
          (item.bounds.left <= prevRect.right + touchPadX) &&
          (item.bounds.right >= prevRect.left - touchPadX);

      final isRightStemAfterCrossbar = prevRect.width > lineH * 0.32 &&
          item.bounds.width < lineH * 0.25 &&
          item.bounds.height > lineH * 0.45 &&
          (item.bounds.left <= prevRect.right + touchPadX * 0.6);

      final strongOverlap = overlapX > minW * 0.32 ||
          (paddedOverlapX > minW * 0.55 &&
              (item.bounds.left - prevRect.right) < touchPadX * 0.4);

      if (strongOverlap ||
          isSmallDotAbove ||
          isCrossbar ||
          isRightStemAfterCrossbar) {
        glyphs.last.add(item);
        glyphRects[glyphRects.length - 1] = prevRect.expandToInclude(item.bounds);
      } else {
        glyphs.add([item]);
        glyphRects.add(item.bounds);
      }
    }

    if (glyphs.isEmpty) return '';

    // 3. Estimate word spacing threshold from horizontal gaps.
    final charWidths = glyphRects.map((r) => r.width).toList()..sort();
    final medianW = charWidths[charWidths.length ~/ 2];
    final spaceThreshold = math.max(lineH * 0.82, medianW * 1.38);

    // Estimate dominant line-level slant so italic/slanted handwriting is normalized uniformly.
    final lineSlantShear = _estimateSlantShear(
      strokes.map((s) => s.points.map((p) => p.offset).toList()).toList(),
    );

    // 4. Recognize each glyph (trying un-sheared and line-deslanted variants).
    final rawCandidates = <List<_CharScore>>[];
    for (int i = 0; i < glyphs.length; i++) {
      final gStrokes = glyphs[i].map((e) => e.stroke).toList();
      final gRect = glyphRects[i];
      rawCandidates.add(
        _classifyGlyph(gStrokes, gRect, lineRect, lineSlantShear),
      );
    }

    // 5. Assemble text with simple case/digit context disambiguation.
    final buf = StringBuffer();
    for (int i = 0; i < rawCandidates.length; i++) {
      if (i > 0) {
        final gap = glyphRects[i].left - glyphRects[i - 1].right;
        if (gap > spaceThreshold) {
          buf.write(' ');
        }
      }
      final chosen = _pickContextualChar(rawCandidates, i);
      buf.write(chosen);
    }
    return buf.toString();
  }

  static List<InkStroke> _splitCursiveStroke(InkStroke stroke, double lineH) {
    final pts = stroke.points;
    if (pts.length < 16) return [stroke];

    final bounds = boundsOfStrokes([stroke]);
    final minSegmentSpan = math.max(10.0, lineH * 0.34);

    // Find local baseline/valley points where horizontal progress advances.
    final splitIndices = <int>[0];
    double lastSplitX = pts.first.x;
    for (int i = 3; i < pts.length - 3; i++) {
      final prevY = pts[i - 2].y;
      final currY = pts[i].y;
      final nextY = pts[i + 2].y;
      final isValley = currY >= prevY && currY >= nextY &&
          currY > bounds.top + bounds.height * 0.52;
      final isPenUpTurn = (pts[i].x - lastSplitX) >= minSegmentSpan;
      if (isValley && isPenUpTurn) {
        splitIndices.add(i);
        lastSplitX = pts[i].x;
      }
    }
    splitIndices.add(pts.length - 1);

    if (splitIndices.length <= 2) return [stroke];

    final parts = <InkStroke>[];
    for (int k = 1; k < splitIndices.length; k++) {
      final start = splitIndices[k - 1];
      final end = splitIndices[k] + 1;
      if (end - start >= 3) {
        parts.add(stroke.copyWith(points: pts.sublist(start, end)));
      }
    }
    return parts.isEmpty ? [stroke] : parts;
  }

  /// ML Kit may normalize capitalization to a dictionary spelling. Only
  /// consider case variants of the letters it already recognized.
  static String restoreEnglishCase(List<InkStroke> ink, List<String> readings, {
    CaseEvidence? evidence, int offsetInLine = 0,
  }) {
    if (readings.isEmpty) return '';
    final text = readings.first;
    if (ink.isEmpty || !RegExp('[A-Za-z]').hasMatch(text)) return text;
    // Count a base letter and its combining marks as one unit. A mixed
    // reading needs an unambiguous alignment before changing any case.
    final units = RegExp(r'[\p{L}\p{N}]\p{M}*', unicode: true)
        .allMatches(text).toList();
    final english = RegExp(r'^[A-Za-z]$');
    final onlyEnglish = units.every((u) => english.hasMatch(u[0]!));
    if (RegExp(r'[^\p{L}\p{M}\p{N}\s.,!?:;၊။’\x27-]', unicode: true)
        .hasMatch(text)) {
      return text;
    }
    final strokes = [
      for (final s in ink)
        if (s.points.isNotEmpty) (s, boundsOfStrokes([s])),
    ]..sort((a, b) => a.$2.left.compareTo(b.$2.left));
    final groups = <List<InkStroke>>[];
    final boxes = <Rect>[];
    for (final (stroke, box) in strokes) {
      // Crossbars, dots and stems usually overlap horizontally. Do not
      // force a cut through a joined letter or a continuous cursive word.
      if (boxes.isNotEmpty && box.left <= boxes.last.right) {
        groups.last.add(stroke);
        boxes.last = boxes.last.expandToInclude(box);
      } else {
        groups.add([stroke]);
        boxes.add(box);
      }
    }
    if (groups.isEmpty || groups.length > units.length) return text;
    final aligned = groups.length == units.length;
    // A connected word should not prevent learning from separate letters
    // elsewhere on the line. Split only at clear, matching word gaps.
    if (!aligned && onlyEnglish && text.contains(' ')) {
      final words = RegExp(r'[A-Za-z]+').allMatches(text).toList();
      final height = boxes.map((b) => b.height).reduce(math.max);
      final breaks = [
        0,
        for (var i = 1; i < boxes.length; i++)
          if (boxes[i].left - boxes[i - 1].right > height * .45) i,
        boxes.length,
      ];
      if (words.length > 1 && breaks.length == words.length + 1 &&
          RegExp(r'^[A-Za-z ]+$').hasMatch(text) &&
          words.indexed.every((p) => breaks[p.$1 + 1] - breaks[p.$1] <= p.$2[0]!.length)) {
        final result = text.split('');
        for (final (i, word) in words.indexed) {
          final run = groups.sublist(breaks[i], breaks[i + 1]).expand((g) => g).toList();
          final value = restoreEnglishCase(run, [
            for (final candidate in readings)
              if (candidate.length == text.length &&
                  candidate.toLowerCase() == text.toLowerCase())
                candidate.substring(word.start, word.end),
          ], evidence: evidence, offsetInLine: offsetInLine + word.start);
          result.setRange(word.start, word.end, value.split(''));
        }
        return result.join();
      }
    }
    if (!aligned && (!onlyEnglish || groups.length < 2)) return text;
    if (aligned && (!onlyEnglish || text.trim().contains(' '))) {
      final result = StringBuffer();
      var offset = 0;
      for (var i = 0; i < units.length;) {
        if (!english.hasMatch(units[i][0]!)) {
          i++;
          continue;
        }
        final start = units[i].start;
        final run = <InkStroke>[];
        while (i < units.length && english.hasMatch(units[i][0]!) &&
            (run.isEmpty || units[i - 1].end == units[i].start)) {
          run.addAll(groups[i++]);
        }
        final end = units[i - 1].end;
        result.write(text.substring(offset, start));
        result.write(restoreEnglishCase(run, [
          for (final candidate in readings)
            if (candidate.length == text.length &&
                candidate.toLowerCase() == text.toLowerCase())
              candidate.substring(start, end),
        ], evidence: evidence, offsetInLine: offsetInLine + start));
        offset = end;
      }
      return (result..write(text.substring(offset))).toString();
    }
    final height = boxes.map((b) => b.height).reduce(math.max);
    if (height < 8 || boxes.any((b) => b.height < height * .28)) return text;

    final bottoms = boxes.map((b) => b.bottom).toList()..sort();
    final baseline = bottoms[(bottoms.length - 1) ~/ 2];
    final top = boxes.map((b) => b.top).reduce(math.min);
    final key = text.toLowerCase();
    final variants = readings.where((s) => s.length == text.length &&
        s.toLowerCase() == key).toList();
    final lowestStart = boxes.map((b) => b.top).reduce(math.max);
    final result = text.split('');
    for (var i = 0; i < groups.length; i++) {
      // With joined ink only the outside edges have a known alignment.
      if (!aligned && i != 0 && i != groups.length - 1) continue;
      final letter = aligned || i == 0 ? units[i] : units.last;
      final index = letter.start;
      final current = result[index];
      final lower = current.toLowerCase();
      final upper = current.toUpperCase();
      final other = current == lower ? upper : lower;
      final supported = variants.any((v) => v[index] == other);
      final box = boxes[i];
      final paths = groups[i]
          .map((s) => s.points.map((p) => p.offset).toList())
          .toList();
      final features = _extractFeatures(paths, paths.length);
      final shear = _estimateSlantShear(paths);
      final upright = shear.abs() < .04 ? features :
          _extractFeatures(_applyShear(paths, shear), paths.length);
      double similarity(_GlyphFeatures glyph, _Prototype proto) {
        final bendDifference = (glyph.curvature - proto.features.curvature).abs();
        return _scorePrototype(glyph, proto) - .1 * bendDifference;
      }
      double score(String label) => _prototypes
          .where((p) => p.label == label)
          .map((p) => math.max(similarity(features, p),
              similarity(upright, p)))
          .fold(0.0, math.max);

      // Compare both forms of the same letter. For similar outlines,
      // use the word's baseline and cap height as independent evidence.
      final upperScore = score(upper);
      final lowerScore = score(lower);
      var advantage = upperScore - lowerScore;
      final confidence = math.max(upperScore, lowerScore);
      if (aligned && groups.length >= 3 && confidence > .55) {
        final start = (box.top - top) / height;
        final drop = (box.bottom - baseline) / height;
        final descender = 'gjpqy'.contains(lower);
        final ascender = 'bdfhijklt'.contains(lower);
        if (descender && drop > .16 && start > .16) {
          advantage -= .38;
        } else if (!ascender && start > .24 && box.height < height * .74) {
          advantage -= .16;
        } else if (descender && drop.abs() < .09 && start < .10 &&
            lowestStart > top + height * .24) {
          advantage += .35;
        }
      }
      final shape = _LetterShape.fromFeatures(features,
          (box.top - top) / height, (box.bottom - baseline) / height,
          box.height / height);
      final position = offsetInLine + index;
      if (aligned) evidence?._features[position] = shape;
      final personal = aligned ? evidence?.profile._vote(lower, shape) ?? 0.0 : 0.0;
      final prior = evidence?.support(position, current) ?? 0.0;
      final model = (advantage * (1 - personal.abs())) + personal;
      final margin = (current == lower ? model : -model) - prior;
      // Require a larger lead for noisier outlines and uncertain boundaries.
      // A matching alternative from the recognizer supplies extra evidence.
      final uncertainty = (1 - confidence).clamp(0.0, 1.0);
      final requiredMargin = uncertainty * (1 - personal.abs()) * (supported ? .5 : 1.0) +
          (aligned ? 0.0 : .08);
      if (margin > requiredMargin) {
        result[index] = other;
      } else if (aligned && evidence != null &&
          ((evidence.closeMatch(position) && margin.abs() < requiredMargin) ||
           (margin > 0 && confidence > .55 && margin > requiredMargin / 2))) {
        evidence.uncertain[position] = other;
      }
    }
    return result.join();
  }

  static List<_CharScore> _classifyGlyph(
    List<InkStroke> strokes,
    Rect glyphRect,
    Rect lineRect,
    double lineSlantShear,
  ) {
    final pointLists =
        strokes.map((s) => s.points.map((p) => p.offset).toList()).toList();
    final strokeCount = pointLists.length;

    // Tiny punctuation checks first
    if (glyphRect.width < lineRect.height * 0.28 &&
        glyphRect.height < lineRect.height * 0.25) {
      if (glyphRect.top > lineRect.top + lineRect.height * 0.6) {
        return const [_CharScore('.', 0.85), _CharScore(',', 0.7)];
      }
      if (glyphRect.width > glyphRect.height * 1.4) {
        return const [_CharScore('-', 0.85)];
      }
    }

    final glyphShear = _estimateSlantShear(pointLists);
    final shears = <double>{0.0, lineSlantShear, glyphShear};
    final bestPerChar = <String, double>{};

    for (final shear in shears) {
      final sheared = shear.abs() < 0.04
          ? pointLists
          : _applyShear(pointLists, shear);
      final feat = _extractFeatures(sheared, strokeCount);
      for (final proto in _prototypes) {
        final sim = _scorePrototype(feat, proto);
        final prev = bestPerChar[proto.label] ?? -1.0;
        if (sim > prev) {
          bestPerChar[proto.label] = sim;
        }
      }
    }

    final ranked = bestPerChar.entries
        .map((e) => _CharScore(e.key, e.value))
        .toList()
      ..sort((a, b) => b.score.compareTo(a.score));

    return ranked.take(5).toList();
  }

  static String _pickContextualChar(
    List<List<_CharScore>> candidates,
    int index,
  ) {
    final list = candidates[index];
    if (list.isEmpty) return '';
    final top = list.first;
    if (list.length == 1) return top.ch;

    // Check neighboring characters to disambiguate O/0, l/I/1, S/5, Z/2.
    bool prevIsDigit = false;
    bool nextIsDigit = false;
    bool prevIsLetter = false;
    bool nextIsLetter = false;
    if (index > 0 && candidates[index - 1].isNotEmpty) {
      final p = candidates[index - 1].first.ch;
      prevIsDigit = _isDigit(p);
      prevIsLetter = _isUpper(p) || _isLower(p);
    }
    if (index + 1 < candidates.length && candidates[index + 1].isNotEmpty) {
      final n = candidates[index + 1].first.ch;
      nextIsDigit = _isDigit(n);
      nextIsLetter = _isUpper(n) || _isLower(n);
    }

    if ((prevIsDigit || nextIsDigit) && !_isDigit(top.ch)) {
      for (final alt in list) {
        if (_isDigit(alt.ch) && alt.score >= top.score - 0.08) {
          return alt.ch;
        }
      }
    }

    if ((prevIsLetter || nextIsLetter) && _isDigit(top.ch)) {
      for (final alt in list) {
        if ((_isUpper(alt.ch) || _isLower(alt.ch)) &&
            alt.score >= top.score - 0.08) {
          return alt.ch;
        }
      }
    }

    return top.ch;
  }

  static bool _isDigit(String s) =>
      s.length == 1 && s.codeUnitAt(0) >= 48 && s.codeUnitAt(0) <= 57;
  static bool _isUpper(String s) =>
      s.length == 1 && s.codeUnitAt(0) >= 65 && s.codeUnitAt(0) <= 90;
  static bool _isLower(String s) =>
      s.length == 1 && s.codeUnitAt(0) >= 97 && s.codeUnitAt(0) <= 122;

  static double _estimateSlantShear(List<List<Offset>> strokes) {
    double sumDx = 0;
    double sumDy = 0;
    for (final s in strokes) {
      for (int i = 1; i < s.length; i++) {
        final dx = s[i].dx - s[i - 1].dx;
        final dy = s[i].dy - s[i - 1].dy;
        if (dy.abs() > dx.abs() * 1.1 && dy.abs() > 1.5) {
          final sign = dy >= 0 ? 1.0 : -1.0;
          sumDx += dx * sign;
          sumDy += dy.abs();
        }
      }
    }
    if (sumDy < 6.0) return 0.0;
    return (-sumDx / sumDy).clamp(-0.42, 0.42);
  }

  static List<List<Offset>> _applyShear(
    List<List<Offset>> strokes,
    double shearX,
  ) {
    return [
      for (final s in strokes)
        [for (final p in s) Offset(p.dx + shearX * p.dy, p.dy)],
    ];
  }

  static _GlyphFeatures _extractFeatures(
    List<List<Offset>> strokes,
    int strokeCount,
  ) {
    double minX = double.infinity;
    double minY = double.infinity;
    double maxX = double.negativeInfinity;
    double maxY = double.negativeInfinity;

    for (final s in strokes) {
      for (final p in s) {
        if (p.dx < minX) minX = p.dx;
        if (p.dy < minY) minY = p.dy;
        if (p.dx > maxX) maxX = p.dx;
        if (p.dy > maxY) maxY = p.dy;
      }
    }

    final rawW = math.max(1e-3, maxX - minX);
    final rawH = math.max(1e-3, maxY - minY);
    final aspect = (rawW / rawH).clamp(0.1, 4.0);

    // Normalize X and Y independently for normal-width glyphs so tall/narrow
    // vs square styles of the same letter (e.g., H, C, O) align on the grid;
    // keep thin vertical glyphs (I, l, 1, !) unstretched horizontally.
    final bool isThinVertical = aspect < 0.32;
    final double scaleX;
    final double scaleY;
    if (isThinVertical) {
      final uniform = 0.8 / rawH;
      scaleX = uniform;
      scaleY = uniform;
    } else {
      scaleX = 0.8 / rawW;
      scaleY = 0.8 / rawH;
    }
    final offX = 0.5 - (rawW * scaleX) * 0.5;
    final offY = 0.5 - (rawH * scaleY) * 0.5;

    final grid = Float64List(_gridSize * _gridSize);
    final dirHist = Float64List(4); // H, V, '/' diag, '\' diag

    void splat(double gx, double gy) {
      final cx = gx.clamp(0.0, _gridSize - 1.0);
      final cy = gy.clamp(0.0, _gridSize - 1.0);
      final ix = cx.round();
      final iy = cy.round();
      for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
          final nx = ix + dx;
          final ny = iy + dy;
          if (nx < 0 || nx >= _gridSize || ny < 0 || ny >= _gridSize) continue;
          final distSq = (nx - cx) * (nx - cx) + (ny - cy) * (ny - cy);
          final weight = math.exp(-distSq * 2.2);
          final idx = ny * _gridSize + nx;
          if (weight > grid[idx]) grid[idx] = weight;
        }
      }
    }

    for (final s in strokes) {
      if (s.isEmpty) continue;
      Offset mapPt(Offset p) => Offset(
            (p.dx - minX) * scaleX + offX,
            (p.dy - minY) * scaleY + offY,
          );
      if (s.length == 1) {
        final mp = mapPt(s.first);
        splat(mp.dx * (_gridSize - 1), mp.dy * (_gridSize - 1));
        continue;
      }
      for (int i = 1; i < s.length; i++) {
        final a = mapPt(s[i - 1]);
        final b = mapPt(s[i]);
        final segDx = b.dx - a.dx;
        final segDy = b.dy - a.dy;
        final segLen = math.sqrt(segDx * segDx + segDy * segDy);
        if (segLen > 1e-4) {
          final adx = segDx.abs();
          final ady = segDy.abs();
          if (adx > ady * 1.9) {
            dirHist[0] += segLen; // horizontal
          } else if (ady > adx * 1.9) {
            dirHist[1] += segLen; // vertical
          } else if (segDx * segDy < 0) {
            dirHist[2] += segLen; // '/' diagonal (y increases downward)
          } else {
            dirHist[3] += segLen; // '\' diagonal
          }
        }
        final dist = segLen * _gridSize;
        final steps = math.max(1, (dist * 2.0).ceil());
        for (int t = 0; t <= steps; t++) {
          final frac = t / steps;
          final px = (a.dx + segDx * frac) * (_gridSize - 1);
          final py = (a.dy + segDy * frac) * (_gridSize - 1);
          splat(px, py);
        }
      }
    }

    // L2 normalize grid and directional orientation histogram
    double normSq = 0;
    for (final v in grid) {
      normSq += v * v;
    }
    final norm = math.sqrt(math.max(1e-6, normSq));
    for (int i = 0; i < grid.length; i++) {
      grid[i] /= norm;
    }

    double dirNormSq = 0;
    for (final v in dirHist) {
      dirNormSq += v * v;
    }
    final dirNorm = math.sqrt(math.max(1e-6, dirNormSq));
    for (int i = 0; i < dirHist.length; i++) {
      dirHist[i] /= dirNorm;
    }

    return _GlyphFeatures(
      curvature: _LetterShape.curvature(strokes),
      grid: grid,
      dirHist: dirHist,
      aspect: aspect,
      strokeCount: strokeCount,
    );
  }

  static double _scorePrototype(_GlyphFeatures input, _Prototype proto) {
    double dot = 0;
    for (int i = 0; i < input.grid.length; i++) {
      dot += input.grid[i] * proto.features.grid[i];
    }
    double dirDot = 0;
    for (int i = 0; i < input.dirHist.length; i++) {
      dirDot += input.dirHist[i] * proto.features.dirHist[i];
    }
    final aspectDiff = (math.log(input.aspect) - math.log(proto.features.aspect)).abs();
    final aspectPenalty = (aspectDiff * 0.06).clamp(0.0, 0.16);
    final strokeDiff = (input.strokeCount - proto.features.strokeCount).abs();
    final strokePenalty = math.min(2, strokeDiff) * 0.035;
    return dot * 0.88 + dirDot * 0.12 - aspectPenalty - strokePenalty;
  }

  static final List<_Prototype> _prototypes = _buildPrototypes();

  static List<_Prototype> _buildPrototypes() {
    final specs = <(String, List<List<Offset>>)>[
      // Uppercase
      ('A', [
        [Offset(0.1, 0.9), Offset(0.5, 0.1), Offset(0.9, 0.9)],
        [Offset(0.25, 0.6), Offset(0.75, 0.6)],
      ]),
      ('A', [
        [Offset(0.1, 0.9), Offset(0.5, 0.1)],
        [Offset(0.5, 0.1), Offset(0.9, 0.9)],
        [Offset(0.25, 0.6), Offset(0.75, 0.6)],
      ]),
      ('B', [
        [Offset(0.2, 0.1), Offset(0.2, 0.9)],
        [
          Offset(0.2, 0.1),
          Offset(0.75, 0.15),
          Offset(0.8, 0.35),
          Offset(0.2, 0.5),
          Offset(0.82, 0.65),
          Offset(0.78, 0.88),
          Offset(0.2, 0.9),
        ],
      ]),
      ('C', [
        [
          Offset(0.85, 0.22),
          Offset(0.55, 0.1),
          Offset(0.22, 0.25),
          Offset(0.15, 0.5),
          Offset(0.22, 0.78),
          Offset(0.55, 0.9),
          Offset(0.85, 0.78),
        ],
      ]),
      ('D', [
        [Offset(0.2, 0.1), Offset(0.2, 0.9)],
        [
          Offset(0.2, 0.1),
          Offset(0.7, 0.18),
          Offset(0.85, 0.5),
          Offset(0.7, 0.82),
          Offset(0.2, 0.9),
        ],
      ]),
      ('E', [
        [Offset(0.2, 0.1), Offset(0.2, 0.9)],
        [Offset(0.2, 0.1), Offset(0.8, 0.1)],
        [Offset(0.2, 0.5), Offset(0.7, 0.5)],
        [Offset(0.2, 0.9), Offset(0.8, 0.9)],
      ]),
      ('E', [
        [Offset(0.8, 0.1), Offset(0.2, 0.1), Offset(0.2, 0.9), Offset(0.8, 0.9)],
        [Offset(0.2, 0.5), Offset(0.7, 0.5)],
      ]),
      ('F', [
        [Offset(0.2, 0.1), Offset(0.2, 0.9)],
        [Offset(0.2, 0.1), Offset(0.8, 0.1)],
        [Offset(0.2, 0.5), Offset(0.7, 0.5)],
      ]),
      ('G', [
        [
          Offset(0.82, 0.22),
          Offset(0.5, 0.1),
          Offset(0.2, 0.3),
          Offset(0.18, 0.65),
          Offset(0.5, 0.9),
          Offset(0.82, 0.75),
          Offset(0.82, 0.52),
          Offset(0.55, 0.52),
        ],
      ]),
      ('H', [
        [Offset(0.2, 0.1), Offset(0.2, 0.9)],
        [Offset(0.8, 0.1), Offset(0.8, 0.9)],
        [Offset(0.2, 0.5), Offset(0.8, 0.5)],
      ]),
      ('I', [
        [Offset(0.5, 0.1), Offset(0.5, 0.9)],
      ]),
      ('I', [
        [Offset(0.25, 0.1), Offset(0.75, 0.1)],
        [Offset(0.5, 0.1), Offset(0.5, 0.9)],
        [Offset(0.25, 0.9), Offset(0.75, 0.9)],
      ]),
      ('J', [
        [
          Offset(0.7, 0.1),
          Offset(0.7, 0.72),
          Offset(0.5, 0.9),
          Offset(0.25, 0.8),
        ],
      ]),
      ('K', [
        [Offset(0.2, 0.1), Offset(0.2, 0.9)],
        [Offset(0.8, 0.1), Offset(0.22, 0.52), Offset(0.82, 0.9)],
      ]),
      ('L', [
        [Offset(0.2, 0.1), Offset(0.2, 0.9), Offset(0.8, 0.9)],
      ]),
      ('M', [
        [
          Offset(0.12, 0.9),
          Offset(0.15, 0.1),
          Offset(0.5, 0.6),
          Offset(0.85, 0.1),
          Offset(0.88, 0.9),
        ],
      ]),
      ('N', [
        [
          Offset(0.18, 0.9),
          Offset(0.18, 0.1),
          Offset(0.82, 0.9),
          Offset(0.82, 0.1),
        ],
      ]),
      ('O', [
        [
          Offset(0.5, 0.1),
          Offset(0.2, 0.28),
          Offset(0.15, 0.55),
          Offset(0.3, 0.85),
          Offset(0.55, 0.9),
          Offset(0.82, 0.72),
          Offset(0.85, 0.42),
          Offset(0.7, 0.16),
          Offset(0.5, 0.1),
        ],
      ]),
      ('P', [
        [Offset(0.2, 0.1), Offset(0.2, 0.9)],
        [
          Offset(0.2, 0.1),
          Offset(0.75, 0.14),
          Offset(0.8, 0.34),
          Offset(0.7, 0.5),
          Offset(0.2, 0.5),
        ],
      ]),
      ('Q', [
        [
          Offset(0.5, 0.1),
          Offset(0.2, 0.3),
          Offset(0.2, 0.72),
          Offset(0.5, 0.88),
          Offset(0.8, 0.7),
          Offset(0.8, 0.3),
          Offset(0.5, 0.1),
        ],
        [Offset(0.58, 0.66), Offset(0.88, 0.92)],
      ]),
      ('R', [
        [Offset(0.2, 0.1), Offset(0.2, 0.9)],
        [
          Offset(0.2, 0.1),
          Offset(0.75, 0.14),
          Offset(0.78, 0.34),
          Offset(0.2, 0.5),
          Offset(0.82, 0.9),
        ],
      ]),
      ('S', [
        [
          Offset(0.78, 0.2),
          Offset(0.5, 0.1),
          Offset(0.22, 0.22),
          Offset(0.28, 0.44),
          Offset(0.74, 0.56),
          Offset(0.8, 0.78),
          Offset(0.5, 0.9),
          Offset(0.2, 0.8),
        ],
      ]),
      ('T', [
        [Offset(0.12, 0.12), Offset(0.88, 0.12)],
        [Offset(0.5, 0.12), Offset(0.5, 0.9)],
      ]),
      ('U', [
        [
          Offset(0.2, 0.1),
          Offset(0.2, 0.7),
          Offset(0.35, 0.88),
          Offset(0.65, 0.88),
          Offset(0.8, 0.7),
          Offset(0.8, 0.1),
        ],
      ]),
      ('V', [
        [Offset(0.15, 0.1), Offset(0.5, 0.9), Offset(0.85, 0.1)],
      ]),
      ('W', [
        [
          Offset(0.1, 0.1),
          Offset(0.3, 0.9),
          Offset(0.5, 0.4),
          Offset(0.7, 0.9),
          Offset(0.9, 0.1),
        ],
      ]),
      ('X', [
        [Offset(0.15, 0.1), Offset(0.85, 0.9)],
        [Offset(0.85, 0.1), Offset(0.15, 0.9)],
      ]),
      ('Y', [
        [Offset(0.15, 0.1), Offset(0.5, 0.5), Offset(0.85, 0.1)],
        [Offset(0.5, 0.5), Offset(0.5, 0.9)],
      ]),
      ('Z', [
        [
          Offset(0.18, 0.12),
          Offset(0.82, 0.12),
          Offset(0.18, 0.88),
          Offset(0.82, 0.88),
        ],
      ]),

      // Lowercase (print & cursive styles)
      ('a', [
        [
          Offset(0.78, 0.35),
          Offset(0.5, 0.25),
          Offset(0.22, 0.45),
          Offset(0.25, 0.8),
          Offset(0.55, 0.88),
          Offset(0.78, 0.65),
          Offset(0.78, 0.35),
          Offset(0.82, 0.88),
        ],
      ]),
      ('b', [
        [
          Offset(0.22, 0.1),
          Offset(0.22, 0.88),
          Offset(0.65, 0.88),
          Offset(0.8, 0.68),
          Offset(0.68, 0.48),
          Offset(0.22, 0.52),
        ],
      ]),
      ('c', [
        [
          Offset(0.78, 0.35),
          Offset(0.5, 0.28),
          Offset(0.22, 0.5),
          Offset(0.3, 0.82),
          Offset(0.78, 0.82),
        ],
      ]),
      ('d', [
        [
          Offset(0.78, 0.5),
          Offset(0.45, 0.42),
          Offset(0.22, 0.62),
          Offset(0.3, 0.88),
          Offset(0.78, 0.82),
          Offset(0.78, 0.1),
          Offset(0.78, 0.88),
        ],
      ]),
      ('e', [
        [
          Offset(0.22, 0.56),
          Offset(0.78, 0.52),
          Offset(0.7, 0.32),
          Offset(0.42, 0.28),
          Offset(0.2, 0.52),
          Offset(0.28, 0.84),
          Offset(0.76, 0.84),
        ],
      ]),
      ('f', [
        [
          Offset(0.74, 0.18),
          Offset(0.56, 0.1),
          Offset(0.42, 0.24),
          Offset(0.42, 0.9),
        ],
        [Offset(0.22, 0.46), Offset(0.68, 0.46)],
      ]),
      ('g', [
        [
          Offset(0.78, 0.32),
          Offset(0.45, 0.25),
          Offset(0.22, 0.42),
          Offset(0.35, 0.62),
          Offset(0.78, 0.55),
          Offset(0.78, 0.86),
          Offset(0.5, 0.95),
          Offset(0.22, 0.86),
        ],
      ]),
      ('h', [
        [
          Offset(0.2, 0.1),
          Offset(0.2, 0.9),
          Offset(0.24, 0.52),
          Offset(0.55, 0.42),
          Offset(0.78, 0.55),
          Offset(0.78, 0.9),
        ],
      ]),
      ('i', [
        [Offset(0.5, 0.38), Offset(0.5, 0.9)],
        [Offset(0.5, 0.14), Offset(0.5, 0.18)],
      ]),
      ('j', [
        [Offset(0.6, 0.36), Offset(0.6, 0.85), Offset(0.35, 0.95)],
        [Offset(0.6, 0.14), Offset(0.6, 0.18)],
      ]),
      ('k', [
        [Offset(0.2, 0.1), Offset(0.2, 0.9)],
        [Offset(0.74, 0.4), Offset(0.22, 0.65), Offset(0.78, 0.9)],
      ]),
      ('l', [
        [Offset(0.48, 0.1), Offset(0.48, 0.88), Offset(0.66, 0.9)],
      ]),
      ('m', [
        [
          Offset(0.12, 0.88),
          Offset(0.14, 0.35),
          Offset(0.34, 0.32),
          Offset(0.5, 0.88),
          Offset(0.52, 0.35),
          Offset(0.74, 0.32),
          Offset(0.88, 0.88),
        ],
      ]),
      ('n', [
        [
          Offset(0.2, 0.88),
          Offset(0.2, 0.32),
          Offset(0.52, 0.28),
          Offset(0.8, 0.44),
          Offset(0.8, 0.88),
        ],
      ]),
      ('o', [
        [
          Offset(0.5, 0.3),
          Offset(0.22, 0.48),
          Offset(0.25, 0.8),
          Offset(0.52, 0.88),
          Offset(0.78, 0.72),
          Offset(0.76, 0.42),
          Offset(0.5, 0.3),
        ],
      ]),
      ('p', [
        [
          Offset(0.22, 0.25),
          Offset(0.22, 0.95),
          Offset(0.22, 0.32),
          Offset(0.68, 0.28),
          Offset(0.8, 0.48),
          Offset(0.65, 0.66),
          Offset(0.22, 0.64),
        ],
      ]),
      ('q', [
        [
          Offset(0.76, 0.32),
          Offset(0.42, 0.28),
          Offset(0.22, 0.48),
          Offset(0.35, 0.68),
          Offset(0.76, 0.6),
          Offset(0.76, 0.95),
        ],
      ]),
      ('r', [
        [
          Offset(0.24, 0.88),
          Offset(0.24, 0.32),
          Offset(0.42, 0.35),
          Offset(0.76, 0.3),
        ],
      ]),
      ('s', [
        [
          Offset(0.75, 0.34),
          Offset(0.45, 0.28),
          Offset(0.24, 0.4),
          Offset(0.38, 0.56),
          Offset(0.74, 0.68),
          Offset(0.68, 0.86),
          Offset(0.26, 0.84),
        ],
      ]),
      ('t', [
        [Offset(0.48, 0.14), Offset(0.48, 0.86), Offset(0.7, 0.88)],
        [Offset(0.22, 0.38), Offset(0.74, 0.38)],
      ]),
      ('u', [
        [
          Offset(0.2, 0.3),
          Offset(0.2, 0.78),
          Offset(0.48, 0.88),
          Offset(0.78, 0.72),
          Offset(0.78, 0.3),
          Offset(0.82, 0.88),
        ],
      ]),
      ('v', [
        [Offset(0.18, 0.32), Offset(0.5, 0.88), Offset(0.82, 0.32)],
      ]),
      ('w', [
        [
          Offset(0.1, 0.32),
          Offset(0.3, 0.88),
          Offset(0.5, 0.5),
          Offset(0.7, 0.88),
          Offset(0.9, 0.32),
        ],
      ]),
      ('x', [
        [Offset(0.2, 0.32), Offset(0.8, 0.88)],
        [Offset(0.8, 0.32), Offset(0.2, 0.88)],
      ]),
      ('y', [
        [Offset(0.2, 0.3), Offset(0.48, 0.66)],
        [Offset(0.8, 0.3), Offset(0.35, 0.94)],
      ]),
      ('z', [
        [
          Offset(0.2, 0.34),
          Offset(0.8, 0.34),
          Offset(0.2, 0.88),
          Offset(0.8, 0.88),
        ],
      ]),

      // Digits
      ('0', [
        [
          Offset(0.5, 0.1),
          Offset(0.24, 0.3),
          Offset(0.24, 0.72),
          Offset(0.5, 0.9),
          Offset(0.76, 0.72),
          Offset(0.76, 0.3),
          Offset(0.5, 0.1),
        ],
      ]),
      ('1', [
        [Offset(0.35, 0.24), Offset(0.52, 0.1), Offset(0.52, 0.9)],
      ]),
      ('2', [
        [
          Offset(0.24, 0.26),
          Offset(0.5, 0.1),
          Offset(0.78, 0.24),
          Offset(0.72, 0.48),
          Offset(0.22, 0.88),
          Offset(0.82, 0.88),
        ],
      ]),
      ('3', [
        [
          Offset(0.24, 0.2),
          Offset(0.56, 0.1),
          Offset(0.78, 0.26),
          Offset(0.45, 0.48),
          Offset(0.78, 0.66),
          Offset(0.68, 0.88),
          Offset(0.22, 0.82),
        ],
      ]),
      ('4', [
        [Offset(0.26, 0.12), Offset(0.2, 0.56), Offset(0.82, 0.56)],
        [Offset(0.68, 0.12), Offset(0.68, 0.9)],
      ]),
      ('5', [
        [
          Offset(0.76, 0.12),
          Offset(0.26, 0.12),
          Offset(0.26, 0.46),
          Offset(0.68, 0.48),
          Offset(0.8, 0.72),
          Offset(0.55, 0.9),
          Offset(0.22, 0.82),
        ],
      ]),
      ('6', [
        [
          Offset(0.7, 0.12),
          Offset(0.35, 0.3),
          Offset(0.22, 0.66),
          Offset(0.45, 0.9),
          Offset(0.76, 0.76),
          Offset(0.68, 0.52),
          Offset(0.28, 0.56),
        ],
      ]),
      ('7', [
        [Offset(0.2, 0.12), Offset(0.8, 0.12), Offset(0.42, 0.9)],
      ]),
      ('8', [
        [
          Offset(0.5, 0.1),
          Offset(0.26, 0.25),
          Offset(0.5, 0.48),
          Offset(0.76, 0.72),
          Offset(0.5, 0.9),
          Offset(0.24, 0.72),
          Offset(0.5, 0.48),
          Offset(0.74, 0.25),
          Offset(0.5, 0.1),
        ],
      ]),
      ('9', [
        [
          Offset(0.76, 0.34),
          Offset(0.5, 0.12),
          Offset(0.24, 0.28),
          Offset(0.36, 0.52),
          Offset(0.76, 0.44),
          Offset(0.76, 0.9),
        ],
      ]),

      // Common punctuation / math
      ('+', [
        [Offset(0.5, 0.2), Offset(0.5, 0.8)],
        [Offset(0.2, 0.5), Offset(0.8, 0.5)],
      ]),
      ('-', [
        [Offset(0.2, 0.5), Offset(0.8, 0.5)],
      ]),
      ('?', [
        [
          Offset(0.28, 0.24),
          Offset(0.5, 0.1),
          Offset(0.74, 0.24),
          Offset(0.5, 0.56),
          Offset(0.5, 0.72),
        ],
        [Offset(0.5, 0.88), Offset(0.5, 0.9)],
      ]),
      ('!', [
        [Offset(0.5, 0.1), Offset(0.5, 0.7)],
        [Offset(0.5, 0.86), Offset(0.5, 0.9)],
      ]),
      ('=', [
        [Offset(0.18, 0.38), Offset(0.82, 0.38)],
        [Offset(0.18, 0.64), Offset(0.82, 0.64)],
      ]),
      // Common handwriting style variants
      ('4', [
        [Offset(0.62, 0.12), Offset(0.18, 0.62), Offset(0.86, 0.62)],
        [Offset(0.62, 0.12), Offset(0.62, 0.9)],
      ]),
      ('7', [
        [Offset(0.2, 0.12), Offset(0.8, 0.12), Offset(0.42, 0.9)],
        [Offset(0.32, 0.52), Offset(0.72, 0.52)],
      ]),
      ('a', [
        [
          Offset(0.72, 0.4),
          Offset(0.45, 0.32),
          Offset(0.2, 0.52),
          Offset(0.24, 0.8),
          Offset(0.52, 0.88),
          Offset(0.72, 0.66),
          Offset(0.72, 0.34),
          Offset(0.82, 0.86),
        ],
      ]),
      ('t', [
        [Offset(0.48, 0.14), Offset(0.48, 0.88)],
        [Offset(0.22, 0.38), Offset(0.74, 0.38)],
      ]),
      ('g', [
        [
          Offset(0.76, 0.38),
          Offset(0.44, 0.3),
          Offset(0.2, 0.5),
          Offset(0.32, 0.72),
          Offset(0.76, 0.62),
          Offset(0.76, 0.94),
          Offset(0.44, 0.98),
        ],
      ]),
      ('y', [
        [Offset(0.2, 0.32), Offset(0.46, 0.68), Offset(0.78, 0.32), Offset(0.38, 0.94)],
      ]),
    ];

    return specs
        .map(
          (spec) => _Prototype(
            spec.$1,
            _extractFeatures(spec.$2, spec.$2.length),
          ),
        )
        .toList();
  }
}

class _StrokeWithBounds {
  const _StrokeWithBounds(this.stroke, this.bounds);
  final InkStroke stroke;
  final Rect bounds;
}

class _CharScore {
  const _CharScore(this.ch, this.score);
  final String ch;
  final double score;
}

class _GlyphFeatures {
  const _GlyphFeatures({
    required this.curvature,
    required this.grid,
    required this.dirHist,
    required this.aspect,
    required this.strokeCount,
  });

  final Float64List grid;
  final double curvature;
  final Float64List dirHist;
  final double aspect;
  final int strokeCount;
}

class _Prototype {
  const _Prototype(this.label, this.features);
  final String label;
  final _GlyphFeatures features;
}
