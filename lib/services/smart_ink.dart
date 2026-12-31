import 'dart:math' as math;
import 'dart:ui';

import '../models/enums.dart';
import '../models/ink_models.dart';
import '../utils/stroke_utils.dart';
import 'handwriting_recognizer.dart';
import 'shape_recognizer.dart';

enum InkGeometry { skip, word, compact, review }

/// Conservative checks shared by all live modes. An abstention keeps the complete source ink.
class SmartInk {
  SmartInk._();

  static final _operators = RegExp(r'[=+*/<>^√×÷±∑∫∞≈≠≤≥∏∂∇∈→−]');
  static final _english = RegExp(r"^[A-Za-z]+(?:['-][A-Za-z]+)*[.,!?:;]?$");
  static final _burmese = RegExp(
    r'^[\u1000-\u102A\u103F\u104C-\u104F][\u1000-\u103F\u104C-\u104F]*[၊။]?$',
  );
  static final _allowedText = RegExp(
    r'[^\x20-\x7E\u1000-\u109F\uAA60-\uAA7F\uA9E0-\uA9FF\u2018\u2019\u201C\u201D]',
  );

  static String normalize(String text) => text
      .replaceAll('’', "'")
      .replaceAll('\u200B', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static final _englishLetter = RegExp(r'^[A-Za-z][.,!?]?$');
  static final _burmeseLetter = RegExp(
    r'^[\u1000-\u102A\u103F\u104C-\u104F][၊။]?$',
  );

  static bool isLetter(String text) =>
      _englishLetter.hasMatch(text) || _burmeseLetter.hasMatch(text);

  static bool _letter(String text, String tag) =>
      (tag == 'en' ? _englishLetter : _burmeseLetter).hasMatch(text);

  static String _key(String text) =>
      normalize(text).toLowerCase().replaceFirst(RegExp(r'[.,!?:;၊။]$'), '');

  static bool _word(String text, String tag) {
    if (tag == 'en') {
      return _english.hasMatch(text) &&
          RegExp('[a-zA-Z]').allMatches(text).length >= 2;
    }
    return _burmese.hasMatch(text) &&
        _key(text).length >= 2 &&
        !RegExp(
          r'([\u102B-\u103E])\1|\u1039(?![\u1000-\u1021])',
        ).hasMatch(text);
  }

  static bool _isValidPhrase(
    String phrase,
    String tag, {
    required bool strict,
    required bool includeLetters,
  }) {
    final parts = phrase.split(' ');
    if (strict && _letter(phrase, tag)) {
      return includeLetters;
    }
    return parts.every((part) => _word(part, tag) || _letter(part, tag)) &&
        (strict || parts.any((part) => _word(part, tag)));
  }

  // Resolve boundaries independently of pass order while retaining the
  // primary reading's letter case and punctuation.
  static String _resolveSpacing(String a, String b) {
    final left = _key(a), right = _key(b);
    if (left == right) return a;
    final candidates = [left, right]..sort((x, y) {
      // A sequence of isolated letters is weaker than a complete word.
      int quality(String s) {
        final parts = s.split(' ');
        if (parts.every(
          (p) => _englishLetter.hasMatch(p) || _burmeseLetter.hasMatch(p),
        )) {
          return 0;
        }
        return parts.length;
      }
      final order = quality(y).compareTo(quality(x));
      return order == 0 ? x.compareTo(y) : order;
    });
    final punctMatch = RegExp(r'[.,!?:;၊။]$').firstMatch(a);
    final trailingPunct = punctMatch?.group(0) ?? '';
    final aBase = trailingPunct.isEmpty
        ? a
        : a.substring(0, a.length - trailingPunct.length);
    final compact = aBase.replaceAll(' ', '');
    final chosen = candidates.first;
    if (compact.length != chosen.replaceAll(' ', '').length) return a;
    var offset = 0;
    final parts = chosen.split(' ');
    final words = <String>[];
    for (final part in parts.take(parts.length - 1)) {
      words.add(compact.substring(offset, offset + part.length));
      offset += part.length;
    }
    return '${[...words, compact.substring(offset)].join(' ')}$trailingPunct';
  }

  // ML Kit does not give comparable confidence scores for the two scripts.
  // Verify each model independently before comparing the surviving readings.
  static List<String> readings(
    Map<String, String> first,
    Map<String, String>? check, {
    bool includeLetters = true,
    bool preferWords = true,
  }) {
    final strict = check != null;
    if (strict &&
        [...first.values, ...check.values].any(
          (t) => hasMath(t) || _allowedText.hasMatch(normalize(t)),
        )) {
      return [];
    }
    final strong = <String>[];
    final letters = <String>[];
    final weak = <String>{};
    for (final entry in first.entries) {
      final tag = entry.key;
      final value = normalize(entry.value);
      if (value.isEmpty) continue;
      var phrase = value;
      if (strict) {
        final other = normalize(check[tag] ?? '');
        final a = _key(value), b = _key(other);
        if (a != b) {
          if (a.replaceAll(' ', '') != b.replaceAll(' ', '')) continue;
          phrase = _resolveSpacing(value, other);
        }
      }
      if (strict && _letter(phrase, tag)) {
        if (includeLetters) letters.add(phrase);
      } else if (_isValidPhrase(
        phrase, tag, strict: strict, includeLetters: includeLetters,
      )) {
        strong.add(phrase);
      } else if (!strict &&
          (tag == 'en'
                  ? RegExp(r'^[\x20-\x7E]+$')
                  : RegExp(
                      r'^[\u1000-\u109F\uAA60-\uAA7F\uA9E0-\uA9FF0-9\s,.!?:;\x27"()\-\u2018\u2019\u201C\u201D]+$',
                    ))
              .hasMatch(value)) {
        weak.add(value);
      }
    }
    // A one-letter prediction from a competing model must not veto a
    // complete word. On compact pen input keep both choices for Review.
    if (strong.isEmpty || !preferWords) strong.addAll(letters);
    return strong.isNotEmpty ? strong : weak.toList();
  }

  // Keep the first two usable predictions per pass. A third prediction
  // can fill a rejected slot, but cannot displace two valid predictions.
  static List<(int, String)> _ranked(
    List<String> values, String tag, bool includeLetters,
  ) {
    final result = <(int, String)>[];
    for (final (rank, raw) in values.take(3).indexed) {
      final value = normalize(raw);
      if (value.isEmpty || hasMath(value) || _allowedText.hasMatch(value)) continue;
      if (!_isValidPhrase(value, tag, strict: true, includeLetters: includeLetters) &&
          mixedReadings({tag: value}, null).isEmpty) {
        continue;
      }
      result.add((rank, value));
      if (result.length == 2) break;
    }
    return result;
  }

  /// Prefer exact agreement, then the lowest combined rank. Abstain on ties.
  static List<String> readingsFromCandidates(
    Map<String, List<String>> first,
    Map<String, List<String>>? check, {
    bool includeLetters = true,
    bool preferWords = true,
  }) {
    final topFirst = {
      for (final e in first.entries) e.key: e.value.isEmpty ? '' : e.value.first,
    };
    final topCheck = check == null
        ? null
        : {
            for (final e in check.entries)
              e.key: e.value.isEmpty ? '' : e.value.first,
          };
    final exact = readings(
      topFirst,
      topCheck,
      includeLetters: includeLetters,
      preferWords: preferWords,
    );
    if (exact.isNotEmpty || check == null) return exact;

    // Keep strict top-1 veto for math and foreign scripts.
    if ([...topFirst.values, ...?topCheck?.values].any(
      (t) => hasMath(t) || _allowedText.hasMatch(normalize(t)),
    )) {
      return [];
    }

    final strong = <String>[];
    final letters = <String>[];
    for (final tag in first.keys) {
      final listA = first[tag] ?? const [];
      final listB = check[tag] ?? const [];
      if (listA.isEmpty || listB.isEmpty) continue;
      final rankedA = _ranked(listA, tag, includeLetters);
      final rankedB = _ranked(listB, tag, includeLetters);

      String? bestPhrase;
      int bestRankSum = listA.length + listB.length;
      bool tied = false;

      for (final (i, rawA) in rankedA) {
        final compactA = _key(rawA).replaceAll(' ', '');
        if (compactA.isEmpty) continue;
        for (final (j, rawB) in rankedB) {
          if (_key(rawB).replaceAll(' ', '') != compactA) continue;
          final phrase = _resolveSpacing(rawA, rawB);
          if (!_isValidPhrase(
            phrase,
            tag,
            strict: true,
            includeLetters: includeLetters,
          )) {
            continue;
          }
          final rankSum = i + j;
          if (i == 2 && j == 2) continue;
          if (rankSum < bestRankSum) {
            bestRankSum = rankSum;
            bestPhrase = phrase;
            tied = false;
          } else if (rankSum == bestRankSum &&
              bestPhrase != null &&
              _key(bestPhrase).replaceAll(' ', '') != compactA) {
            tied = true;
          }
          break;
        }
      }

      if (bestPhrase != null && !tied) {
        if (_letter(bestPhrase, tag)) {
          if (includeLetters) letters.add(bestPhrase);
        } else {
          strong.add(bestPhrase);
        }
      }
    }
    if (strong.isEmpty || !preferWords) strong.addAll(letters);
    return strong;
  }

  /// Ranked top-N variant of [mixedReadings].
  static List<String> mixedReadingsFromCandidates(
    Map<String, List<String>> first,
    Map<String, List<String>>? check,
  ) {
    final topFirst = {
      for (final e in first.entries) e.key: e.value.isEmpty ? '' : e.value.first,
    };
    final topCheck = check == null
        ? null
        : {
            for (final e in check.entries)
              e.key: e.value.isEmpty ? '' : e.value.first,
          };
    final exact = mixedReadings(topFirst, topCheck);
    if (exact.isNotEmpty || check == null) return exact;
    // A secondary mixed guess must not supersede an agreed top reading.
    if (readings(topFirst, topCheck).isNotEmpty ||
        [...topFirst.values, ...?topCheck?.values].any(
          (t) => hasMath(t) || _allowedText.hasMatch(normalize(t)),
        )) {
      return [];
    }

    final results = <String>{};
    int? bestRank;
    for (final tag in first.keys) {
      final listA = first[tag] ?? const [];
      final listB = check[tag] ?? const [];
      final rankedA = _ranked(listA, tag, true);
      final rankedB = _ranked(listB, tag, true);
      for (final (i, a) in rankedA) {
        for (final (j, b) in rankedB) {
          if (i == 2 && j == 2) continue;
          final matched = mixedReadings(
            {tag: a},
            {tag: b},
          );
          if (matched.isEmpty) continue;
          final rank = i + j;
          if (bestRank != null && rank > bestRank) continue;
          if (bestRank == null || rank < bestRank) results.clear();
          bestRank = rank;
          results.addAll(matched);
        }
      }
    }
    return results.toList();
  }

  static String script(String value) =>
      RegExp(r'[\u1000-\u109F]').hasMatch(value) ? 'my' : 'en';

  static List<String> mixedReadings(
    Map<String, String> first,
    Map<String, String>? check,
  ) {
    final results = <String>{};
    for (final entry in first.entries) {
      var value = normalize(entry.value);
      if (value.isEmpty) continue;
      if (check != null) {
        final other = normalize(check[entry.key] ?? '');
        final a = _key(value), b = _key(other);
        if (a != b) {
          if (a.replaceAll(' ', '') != b.replaceAll(' ', '')) continue;
          value = _resolveSpacing(value, other);
        }
      }
      final pieces = RegExp(
        r"[A-Za-z]+(?:['-][A-Za-z]+)*[.,!?]?|[\u1000-\u103F\u104C-\u104F]+[၊။]?",
      ).allMatches(value).map((m) => m[0]!).toList();
      if (pieces.join() != value.replaceAll(' ', '') ||
          pieces.map(script).toSet().length != 2) {
        continue;
      }
      if (pieces.every((p) => _word(p, script(p)) || _letter(p, script(p)))) {
        results.add(value);
      }
    }
    return results.toList();
  }

  /// Inserts a single space at direct Latin <-> Myanmar script boundaries so
  /// mixed sentences stay readable even when a recognizer omits the gap.
  static String spaceScriptTransitions(String text) => text
      .replaceAllMapped(
        RegExp(r'([A-Za-z.,!?])([\u1000-\u103F\u104C-\u104F\uAA60-\uAA7F\uA9E0-\uA9FF])'),
        (m) => '${m[1]} ${m[2]}',
      )
      .replaceAllMapped(
        RegExp(r'([\u1000-\u103F\u104C-\u104F\uAA60-\uAA7F\uA9E0-\uA9FF၊။])([A-Za-z])'),
        (m) => '${m[1]} ${m[2]}',
      );

  static bool hasMath(String text) =>
      _operators.hasMatch(text) ||
      RegExp(r'\d\s*[-:]\s*\d|[₀-₉⁰¹²³⁴⁵⁶⁷⁸⁹]').hasMatch(text);

  // A pair of horizontal bars, a plus sign, or a fraction bar can make an
  // entire line a formula, even when individual terms resemble real words.
  static bool looksLikeFormula(List<InkStroke> line) {
    final h = HandwritingRecognizer.boundsOfStrokes(line).height;
    if (h < 1) return false;
    final rects = [
      for (final s in line) HandwritingRecognizer.boundsOfStrokes([s]),
    ];
    bool isFlatStroke(InkStroke s) {
      final pts = s.points;
      if (pts.length < 2) return false;
      var length = 0.0;
      for (var i = 1; i < pts.length; i++) {
        length += (pts[i].offset - pts[i - 1].offset).distance;
      }
      final chord = (pts.last.offset - pts.first.offset).distance;
      return chord > 0 && length <= chord * 1.15;
    }
    bool bar(int idx) {
      final r = rects[idx];
      return r.width > h * .30 &&
          r.height < r.width * .15 &&
          isFlatStroke(line[idx]);
    }
    for (var i = 0; i < rects.length; i++) {
      if (!bar(i)) continue;
      final a = rects[i];
      if (a.width > h * 1.5) return true;
      for (var j = 0; j < rects.length; j++) {
        if (i == j) continue;
        final b = rects[j];
        final overlap = math.min(a.right, b.right) - math.max(a.left, b.left);
        if (bar(j) &&
            overlap > math.max(a.width, b.width) * .68 &&
            (a.center.dy - b.center.dy).abs() < a.width * .85) {
          return true;
        }
        if (b.height > a.width * .55 &&
            b.height < a.width * 1.45 &&
            b.width < b.height * .18 &&
            (b.center - a.center).distance < a.width * .2) {
          return true;
        }
      }
    }
    return false;
  }

  static bool possibleWord(List<InkStroke> ink) {
    final kind = geometry(ink);
    return kind == InkGeometry.word || kind == InkGeometry.compact;
  }

  // Narrow letters, dotted stems and block capitals need not have a loop,
  // a minimum number of samples, or a curved stroke. Distinguish them from
  // ink that is too similar to a simple drawing to replace automatically.
  static InkGeometry geometry(List<InkStroke> ink) {
    if (ink.isEmpty || ink.any((s) => s.isStraightLine || s.points.isEmpty)) {
      return InkGeometry.skip;
    }
    final b = HandwritingRecognizer.boundsOfStrokes(ink);
    if (b.height < 6) return InkGeometry.skip;
    var distance = 0.0;
    var bent = false;
    for (final s in ink) {
      var length = 0.0;
      for (var i = 1; i < s.points.length; i++) {
        length += (s.points[i].offset - s.points[i - 1].offset).distance;
      }
      distance += length;
      final chord = (s.points.last.offset - s.points.first.offset).distance;
      if (length > chord * 1.12 && length > b.height * .35) bent = true;
    }
    if (distance >= 15 * (b.width + b.height)) return InkGeometry.skip;
    if (ink.length == 1) {
      final s = ink.single;
      final shape = ShapeRecognizer.recognize(
        points: s.points,
        tool: s.tool,
        colorValue: s.colorValue,
        width: s.width,
        opacity: s.opacity,
        id: s.id,
      );
      if (shape.shape?.kind == ShapeKind.ellipse) return InkGeometry.review;
      if (shape.shape != null) return InkGeometry.skip;
      if (!bent || shape.matched) {
        // The Hold Snap line tolerance is deliberately generous. For a
        // small slanted letter, measure the bend relative to the stem.
        final start = s.points.first.offset;
        final end = s.points.last.offset;
        final turn = s.points.any(
          (p) =>
              StrokeUtils.distancePointToSegment(p.offset, start, end) >
              b.height * .12,
        );
        if (turn && b.width <= b.height * 1.5) return InkGeometry.compact;
        return b.width <= b.height * .5 ? InkGeometry.review : InkGeometry.skip;
      }
      if (s.points.length < 8 || b.width < b.height * .72) {
        return InkGeometry.compact;
      }
    }
    if (!bent || b.width < b.height * .48) {
      if (b.width > b.height * 2 || ink.length > 6) return InkGeometry.skip;
      return InkGeometry.compact;
    }
    return InkGeometry.word;
  }

  /// Split in pen order before any spatial clustering. A tall final
  /// character on the next line must not bridge two overlapping rows.
  /// Ignore small return strokes such as delayed dots and vowel marks.
  static Iterable<List<InkStroke>> writingRuns(List<InkStroke> strokes) sync* {
    Rect? row;
    var start = 0;
    for (final (index, stroke) in strokes.indexed) {
      final box = HandwritingRecognizer.boundsOfStrokes([stroke]);
      if (row != null &&
          row.height >= 6 &&
          row.width >= 1.5 * row.height &&
          box.height >= .45 * row.height &&
          box.center.dy - row.center.dy >= .60 * row.height &&
          box.center.dx < row.left + .45 * row.width &&
          strokes[index - 1].points.isNotEmpty &&
          strokes[index - 1].points.last.x - box.center.dx > .45 * row.width) {
        yield strokes.sublist(start, index);
        start = index;
        row = null;
      }
      row = row?.expandToInclude(box) ?? box;
    }
    if (start < strokes.length) yield strokes.sublist(start);
  }

  static List<List<InkStroke>> words(
    List<InkStroke> line, {
    bool protection = true,
  }) {
    if (line.isEmpty || (protection && looksLikeFormula(line))) {
      return [];
    }
    final bounded = [
      for (final s in line)
        (stroke: s, rect: HandwritingRecognizer.boundsOfStrokes([s])),
    ]..sort((a, b) => a.rect.left.compareTo(b.rect.left));
    final lineHeight = HandwritingRecognizer.boundsOfStrokes(line).height;
    final bodyHeights = bounded
        .map((e) => e.rect.height)
        .where((h) => h >= math.max(6.0, lineHeight * 0.18))
        .toList()
      ..sort();
    // Dampen only extreme height outliers so normal phrases (e.g. "I am") stay grouped.
    double refHeight = lineHeight;
    if (bodyHeights.length >= 3) {
      final p75 = bodyHeights[((bodyHeights.length - 1) * 3) ~/ 4];
      if (lineHeight > p75 * 2.2) {
        refHeight = math.min(lineHeight, p75 * 1.4);
      }
    }
    final gap = math.max(5.0, refHeight * .38);
    final groups = <Set<String>>[];
    double right = double.negativeInfinity;
    for (final item in bounded) {
      if (item.rect.left - right > gap) groups.add(<String>{});
      groups.last.add(item.stroke.id);
      right = math.max(right, item.rect.right);
    }
    // Restore pen order after spatial grouping (especially Burmese marks).
    return [
      for (final ids in groups) line.where((s) => ids.contains(s.id)).toList(),
    ];
  }
}
