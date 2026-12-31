import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart'
    as digital_ink;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

import '../models/ink_models.dart';
import '../models/note_page.dart';
import '../utils/page_export_renderer.dart';
import 'case_memory.dart';
import 'handwriting_recognizer.dart';
import 'storage_service.dart';
import 'smart_ink.dart';

class RecognizedHandwritingLine {
  const RecognizedHandwritingLine({
    required this.text,
    required this.bounds,
    required this.strokes,
    this.options = const [],
  });

  final List<String> options;
  final String text;
  final Rect bounds;
  final List<InkStroke> strokes;
}

typedef _Reading = ({
  Map<String, List<String>> first,
  Map<String, List<String>>? second,
});

class OcrService {
  OcrService(this._storage);

  final StorageService _storage;
  late final _memory = CaseMemory(_storage);

  Future<void> prepareCaseProfile() => _memory.prepare();

  Future<void> resetCaseProfile() => _memory.reset();

  Future<bool> learnCaseCorrection(
    List<InkStroke> ink,
    String before,
    String after, {
    bool learnShapes = true,
    CaseEdit? edit,
  }) => _memory.learn(ink, before, after, learnShapes: learnShapes, edit: edit);

  Future<bool> restoreCaseEdit(CaseEdit edit, {required bool redo}) =>
      _memory.restore(edit, redo: redo);

  bool _canResolveCase(RecognizedHandwritingLine line) =>
      line.options.isEmpty &&
      RegExp('[a-zA-Z]').hasMatch(line.text) &&
      !SmartInk.hasMath(line.text);

  RecognizedHandwritingLine _resolveCase(
    RecognizedHandwritingLine line,
    List<Map<String, double>> scores,
    Map<String, String>? patterns,
  ) {
    if (!_canResolveCase(line)) return line;
    final decision = CaseEvidence(_memory.profile, line.text, scores)
        .decide(line.strokes, patterns: patterns);
    return RecognizedHandwritingLine(
      text: decision.text, options: decision.options,
      bounds: line.bounds, strokes: line.strokes,
    );
  }

  // Cached per language tag so we do not await DigitalInkRecognizer.close()
  // (the plugin's Android handler omits result.success on close).
  static final Map<String, digital_ink.DigitalInkRecognizer>
  _digitalInkRecognizers = {};
  static final digital_ink.DigitalInkRecognizerModelManager _inkModelManager =
      digital_ink.DigitalInkRecognizerModelManager();

  bool get isSupported => Platform.isAndroid || Platform.isIOS;

  /// Merges consecutive accepted segments on the same horizontal row into one
  /// readable sentence while preserving spaces, stopping across unaccepted
  /// strokes (protected math or review items), and keeping wide column gaps
  /// separate.
  static List<RecognizedHandwritingLine> mergeLineSegments(
    List<RecognizedHandwritingLine> segments, {
    List<InkStroke> unacceptedStrokes = const [],
    bool spaceScriptTransitions = true,
  }) {
    if (segments.isEmpty) return const [];
    final heights = segments
        .map((s) => s.bounds.height)
        .where((h) => h >= 10.0)
        .toList()
      ..sort();
    final medianH =
        heights.isEmpty ? 28.0 : heights[heights.length ~/ 2].clamp(14.0, 120.0);

    final orderedByY = [...segments]
      ..sort((a, b) => a.bounds.center.dy.compareTo(b.bounds.center.dy));

    final rows = <List<RecognizedHandwritingLine>>[];
    final rowBounds = <Rect>[];
    for (final seg in orderedByY) {
      int bestRow = -1;
      double bestDist = double.infinity;
      for (int i = 0; i < rows.length; i++) {
        final rb = rowBounds[i];
        final overlapY = math.min(rb.bottom, seg.bounds.bottom) -
            math.max(rb.top, seg.bounds.top);
        final minH = math.max(1.0, math.min(rb.height, seg.bounds.height));
        final cyDist = (rb.center.dy - seg.bounds.center.dy).abs();
        final sameRow = overlapY > minH * 0.15 ||
            cyDist <= math.max(18.0, medianH * 0.7);
        if (sameRow && cyDist < bestDist) {
          bestDist = cyDist;
          bestRow = i;
        }
      }
      if (bestRow >= 0) {
        rows[bestRow].add(seg);
        rowBounds[bestRow] = rowBounds[bestRow].expandToInclude(seg.bounds);
      } else {
        rows.add([seg]);
        rowBounds.add(seg.bounds);
      }
    }

    final unacceptedRects = [
      for (final s in unacceptedStrokes)
        HandwritingRecognizer.boundsOfStrokes([s]),
    ];

    String joinWords(String left, String right) {
      final a = left.trim();
      final b = right.trim();
      if (a.isEmpty) return b;
      if (b.isEmpty) return a;
      final attachTight =
          RegExp(r'^[.,!?:;)\]\}၊။]').hasMatch(b) ||
          RegExp(r'[(\[\{]$').hasMatch(a);
      return attachTight ? '$a$b' : '$a $b';
    }

    final merged = <RecognizedHandwritingLine>[];
    for (final row in rows) {
      row.sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
      var currentText = row.first.text.trim();
      var currentBounds = row.first.bounds;
      var currentStrokes = [...row.first.strokes];
      var currentOptions = row.first.options;

      for (int i = 1; i < row.length; i++) {
        final next = row[i];
        final gap = next.bounds.left - currentBounds.right;
        final refH = math.max(currentBounds.height, next.bounds.height);
        final rowTop = math.min(currentBounds.top, next.bounds.top);
        final rowBottom = math.max(currentBounds.bottom, next.bounds.bottom);
        final blocked = gap > 0 &&
            unacceptedRects.any((sb) {
              final overlapY =
                  math.min(rowBottom, sb.bottom) - math.max(rowTop, sb.top);
              return overlapY > 0 &&
                  sb.right > currentBounds.right &&
                  sb.left < next.bounds.left;
            });

        // Keep widely separated bilingual labels independently editable.
        // Adjacent mixed writing and same-language phrases still join.
        final separateLabels = spaceScriptTransitions &&
            gap > refH * 1.5 &&
            SmartInk.script(currentText) != SmartInk.script(next.text);
        if (!blocked &&
            !separateLabels &&
            gap <= refH * 2.2 &&
            currentOptions.isEmpty &&
            next.options.isEmpty) {
          currentText = joinWords(currentText, next.text);
          currentBounds = currentBounds.expandToInclude(next.bounds);
          currentStrokes.addAll(next.strokes);
        } else {
          final finalized = spaceScriptTransitions
              ? SmartInk.spaceScriptTransitions(currentText)
              : currentText;
          merged.add(
            RecognizedHandwritingLine(
              text: finalized,
              bounds: currentBounds,
              strokes: currentStrokes,
              options: currentOptions,
            ),
          );
          currentText = next.text.trim();
          currentBounds = next.bounds;
          currentStrokes = [...next.strokes];
          currentOptions = next.options;
        }
      }

      final finalized = spaceScriptTransitions
          ? SmartInk.spaceScriptTransitions(currentText)
          : currentText;
      merged.add(
        RecognizedHandwritingLine(
          text: finalized,
          bounds: currentBounds,
          strokes: currentStrokes,
          options: currentOptions,
        ),
      );
    }

    merged.sort((a, b) {
      final dy = a.bounds.top.compareTo(b.bounds.top);
      return dy != 0 ? dy : a.bounds.left.compareTo(b.bounds.left);
    });
    return merged;
  }

  Future<bool> isDigitalInkModelReady({String languageCode = 'en'}) async {
    if (!isSupported) return false;
    try {
      return await _inkModelManager
          .isModelDownloaded(languageCode)
          .timeout(const Duration(seconds: 5), onTimeout: () => false);
    } catch (_) {
      return false;
    }
  }

  final _downloads = <String, Future<bool>>{};

  Future<bool> ensureDigitalInkModelReady({String languageCode = 'en'}) {
    if (languageCode == 'auto') {
      return Future.wait([
        ensureDigitalInkModelReady(languageCode: 'en'),
        ensureDigitalInkModelReady(languageCode: 'my'),
      ]).then((states) => states.every((ready) => ready));
    }
    return _downloads.putIfAbsent(
      languageCode,
      () => _prepareModel(languageCode).whenComplete(() {
        _downloads.remove(languageCode);
      }),
    );
  }

  Future<bool> _prepareModel(String languageCode) async {
    if (!isSupported) return false;
    try {
      if (await isDigitalInkModelReady(languageCode: languageCode)) {
        return true;
      }
      final ok = await _inkModelManager
          .downloadModel(languageCode, isWifiRequired: false)
          .timeout(const Duration(seconds: 25), onTimeout: () => false);
      if (ok) return true;
      return await isDigitalInkModelReady(languageCode: languageCode);
    } catch (_) {
      return false;
    }
  }

  List<List<InkStroke>> _groupLines(List<InkStroke> inkStrokes) {
    final lines = HandwritingRecognizer.segmentLines(inkStrokes);
    if (lines.isNotEmpty) {
      // Attach small marks above or below a base letter before recognition.
      // The generic line segmenter can put these on a separate line.
      for (final marks in [...lines]) {
        if (!lines.contains(marks)) continue;
        final mark = HandwritingRecognizer.boundsOfStrokes(marks);
        List<InkStroke>? nearest;
        var bestGap = double.infinity;
        for (final candidate in lines) {
          if (identical(candidate, marks)) continue;
          final base = HandwritingRecognizer.boundsOfStrokes(candidate);
          // A dotted stem can have a large gap relative to its own height.
          // A printed Y has a fork and a narrow stem of similar heights.
          final dot =
              mark.height <= base.height * .2 &&
              mark.width <= base.height * .3 &&
              mark.bottom < base.top &&
              mark.center.dx >= base.left - base.height * .12 &&
              mark.center.dx <= base.right + base.height * .12;
          final fork =
              marks.length == 1 &&
              candidate.length == 1 &&
              base.width <= base.height * .35 &&
              mark.width >= base.height * .65 &&
              mark.height <= base.height * .85 &&
              mark.bottom <= base.top &&
              (mark.center.dx - base.center.dx).abs() <= mark.width * .45;
          if (base.height < 4 ||
              (!fork && mark.height > base.height * .5) ||
              mark.right < base.left - base.height * .25 ||
              mark.left > base.right + base.height * .25) {
            continue;
          }
          final gap = math.max(mark.top - base.bottom, base.top - mark.bottom);
          if (gap < bestGap && gap <= base.height * (dot ? 1.45 : .4)) {
            nearest = candidate;
            bestGap = gap;
          }
        }
        if (nearest != null) {
          nearest.addAll(marks);
          lines.remove(marks);
        }
      }
      // Burmese vowel signs can be drawn after the consonant to their right.
      // Preserve capture order within each line for the digital ink model.
      final order = {
        for (final (i, stroke) in inkStrokes.indexed) stroke.id: i,
      };
      for (final line in lines) {
        line.sort((a, b) => order[a.id]!.compareTo(order[b.id]!));
      }
    }
    return lines;
  }

  Future<List<RecognizedHandwritingLine>> recognizeHandwritingLines({
    required List<InkStroke> strokes,
    String languageCode = 'en',
    void Function(String status)? onStatus,
    bool protection = false,
  }) async {
    final inkStrokes = HandwritingRecognizer.filterInkStrokes(strokes);
    if (inkStrokes.isEmpty) return const [];

    final lines = <List<InkStroke>>[
      for (final run in SmartInk.writingRuns(inkStrokes)) ..._groupLines(run),
    ];
    lines.sort(
      (a, b) => HandwritingRecognizer.boundsOfStrokes(
        a,
      ).top.compareTo(HandwritingRecognizer.boundsOfStrokes(b).top),
    );
    if (lines.isEmpty) return const [];

    if (!isSupported) {
      if (protection || languageCode != 'en') return const [];
      final readings = [
        for (final line in lines)
          RecognizedHandwritingLine(
            text: HandwritingRecognizer.recognizeLine(line).trim(),
            bounds: HandwritingRecognizer.boundsOfStrokes(line),
            strokes: line,
          ),
      ];
      final patterns = await _memory.lookup(
        readings.where(_canResolveCase).map((line) => line.text),
      );
      return [
        for (final line in readings) _resolveCase(line, const [], patterns),
      ];
    }

    final digitalInkReady = await ensureDigitalInkModelReady(
      languageCode: protection ? 'auto' : languageCode,
    );

    if (!digitalInkReady && (protection || languageCode != 'en')) {
      final need = protection
          ? 'Smart Ink needs English and Burmese models.'
          : switch (languageCode) {
              'auto' => 'Auto needs both models.',
              'my' => 'Burmese model unavailable.',
              _ => 'English model unavailable.',
            };
      onStatus?.call('$need Connect to download. Original ink kept.');
      return const [];
    }
    if (protection || languageCode == 'auto' || languageCode == 'my') {
      return _recognizeWords(lines, languageCode, protection);
    }
    digital_ink.DigitalInkRecognizer? inkRecognizer;
    if (digitalInkReady) {
      inkRecognizer = _digitalInkRecognizers.putIfAbsent(
        languageCode,
        () => digital_ink.DigitalInkRecognizer(languageCode: languageCode),
      );
    }

    TextRecognizer? visionRecognizer;
    Directory? tempDir;
    int tempCounter = 0;

    Future<String> recognizeBytesVision(Uint8List pngBytes) async {
      visionRecognizer ??= TextRecognizer(script: TextRecognitionScript.latin);
      tempDir ??= await getTemporaryDirectory();
      final tempFile = File(
        '${tempDir!.path}${Platform.pathSeparator}ocr_line_${DateTime.now().millisecondsSinceEpoch}_${tempCounter++}.png',
      );
      await tempFile.writeAsBytes(pngBytes, flush: true);
      try {
        final inputImage = InputImage.fromFilePath(tempFile.path);
        final recognized = await visionRecognizer!.processImage(inputImage);
        return recognized.text.trim();
      } catch (_) {
        return '';
      } finally {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      }
    }

    final results = <RecognizedHandwritingLine>[];
    String preContext = '';

    try {
      for (final line in lines) {
        final bounds = HandwritingRecognizer.boundsOfStrokes(line);
        String lineText = '';
        final scores = <String, double>{};

        // 1. Primary: Google ML Kit Digital Ink Recognition (neural stroke OCR)
        if (inkRecognizer != null) {
          final candidates = await _recognizeCandidatesWithDigitalInk(
            recognizer: inkRecognizer,
            line: line,
            bounds: bounds,
            preContext: preContext,
            scores: scores,
          );
          lineText = candidates.firstOrNull ?? '';
        }

        // 2. Fallback: Multi-style clean black-on-white ML Kit Text Recognition
        if (languageCode == 'en' && lineText.isEmpty) {
          lineText = await _recognizeHandwrittenLineVision(
            line: line,
            bounds: bounds,
            recognizeBytes: recognizeBytesVision,
          );
        }

        // If neither on-device recognizer found text, keep this line empty.
        // A nearest-template guess would overwrite ink with unrelated letters.
        final reading = RecognizedHandwritingLine(
          text: lineText,
          bounds: bounds,
          strokes: line,
        );
        final resolved = _resolveCase(
          reading,
          [scores],
          _canResolveCase(reading) ? await _memory.lookup([lineText]) : null,
        );
        results.add(resolved);
        lineText = resolved.text;

        if (lineText.isNotEmpty) {
          preContext = _tailContext(preContext, lineText);
        }
      }
    } finally {
      if (visionRecognizer != null) {
        await visionRecognizer!.close();
      }
    }

    return results;
  }

  static String _tailContext(String prev, String addition) {
    final combined = '$prev $addition'.trim();
    final runes = combined.runes.toList();
    if (runes.length <= 20) return combined;
    var start = runes.length - 20;
    while (start < runes.length) {
      final code = runes[start];
      if (code == 0x1039) {
        start += (start + 1 < runes.length) ? 2 : 1;
        continue;
      }
      if (start > 0 && runes[start - 1] == 0x1039) {
        start++;
        continue;
      }
      if (_isMyanmarCombiningMark(code)) {
        start++;
        continue;
      }
      break;
    }
    return String.fromCharCodes(runes.sublist(start));
  }

  static bool _isMyanmarCombiningMark(int code) =>
      (code >= 0x102B && code <= 0x103E) ||
      (code >= 0x1056 && code <= 0x1059) ||
      (code >= 0x105E && code <= 0x1060) ||
      (code >= 0x1062 && code <= 0x1064) ||
      (code >= 0x1067 && code <= 0x106D) ||
      (code >= 0x1071 && code <= 0x1074) ||
      (code >= 0x1082 && code <= 0x108D) ||
      code == 0x108F ||
      (code >= 0x109A && code <= 0x109D);

  Future<List<RecognizedHandwritingLine>> _recognizeWords(
    List<List<InkStroke>> lines,
    String language,
    bool protection,
  ) async {
    final results = <RecognizedHandwritingLine>[];
    final burmeseOnly = language == 'my' && !protection;
    for (final line in lines) {
      // Keep each model/pass separate. Speculative splits use their own ink.
      final evidence = Map<List<InkStroke>, List<Map<String, double>>>.identity();
      final resultStart = results.length;
      final lineH = math.max(16.0, HandwritingRecognizer.boundsOfStrokes(line).height);
      final accepted = <RecognizedHandwritingLine>[];
      final mathBounds = <Rect>[];
      String enContext = '';
      String myContext = '';

      String appendContext(String prev, String word) => _tailContext(prev, word);

      for (final word in SmartInk.words(line, protection: protection)) {
        final geometry = protection
            ? SmartInk.geometry(word)
            : InkGeometry.word;
        if (geometry == InkGeometry.skip) continue;
        final bounds = HandwritingRecognizer.boundsOfStrokes(word);
        Future<_Reading> recognize(List<InkStroke> part) async {
          final area = HandwritingRecognizer.boundsOfStrokes(part);
          Future<List<String>> read(String tag, bool verify) async {
            final model = _digitalInkRecognizers.putIfAbsent(
              tag,
              () => digital_ink.DigitalInkRecognizer(languageCode: tag),
            );
            final ctx = tag == 'en' ? enContext : myContext;
            final scores = <String, double>{};
            final candidates = await _recognizeCandidatesWithDigitalInk(
              recognizer: model,
              line: part,
              bounds: area,
              preContext: verify ? '' : ctx,
              useWritingArea: !verify,
              propagateFailure: true,
              scores: scores,
            );
            if (language != 'my' && scores.isNotEmpty) {
              evidence.putIfAbsent(part, () => []).add(scores);
            }
            return candidates;
          }

          Future<Map<String, List<String>>> pass(bool verify) async {
            // Without protection Burmese needs only its own installed model.
            if (burmeseOnly) return {'my': await read('my', verify)};
            final pair = await Future.wait([
              read('en', verify),
              read('my', verify),
            ]);
            return {'en': pair.first, 'my': pair.last};
          }

          final primary = await pass(false);
          return (first: primary, second: protection ? await pass(true) : null);
        }

        final reading = await recognize(word);
        final first = reading.first, second = reading.second;
        final topFirst = {
          for (final e in first.entries)
            e.key: e.value.isEmpty ? '' : e.value.first,
        };
        final topSecond = second == null
            ? null
            : {
                for (final e in second.entries)
                  e.key: e.value.isEmpty ? '' : e.value.first,
              };
        if (protection &&
            [...topFirst.values, ...?topSecond?.values].any(SmartInk.hasMath)) {
          mathBounds.add(bounds);
          continue;
        }
        // Avoid reducing an entire phrase to one letter. A single short
        // group can be a character, even when it contains several strokes.
        final compact =
            bounds.width <= bounds.height * (word.length == 1 ? 3 : 2) &&
            word.length <= 8;
        // Preserve the unprotected mode's support for digits and punctuation.
        final choices = burmeseOnly
            ? [if (topFirst['my']!.isNotEmpty) topFirst['my']!]
            : SmartInk.readingsFromCandidates(
                first,
                second,
                includeLetters: compact,
                preferWords: geometry == InkGeometry.word,
              );
        if (burmeseOnly && choices.isEmpty) continue;
        final mixed = SmartInk.mixedReadingsFromCandidates(first, second);
        if (mixed.isNotEmpty && language == 'auto') {
          accepted.add(
            RecognizedHandwritingLine(
              text: mixed.length == 1 ? mixed.single : '',
              options: mixed.length == 1 ? const [] : mixed,
              bounds: bounds,
              strokes: word,
            ),
          );
          continue;
        }
        // Check a single accepted word before assigning the entire group
        // to it. A Myanmar combining mark alone is not a word boundary.
        final checkEnglish = language == 'auto' &&
            choices.length == 1 &&
            RegExp(r"^[a-zA-Z][a-zA-Z'-]+[.,!?:;]?$").hasMatch(choices.single);
        final checkBurmese = language == 'my' &&
            choices.length == 1 &&
            RegExp(r'[က-ဪဿ]').hasMatch(choices.single) &&
            !choices.single.contains(' ') &&
            (!SmartInk.isLetter(choices.single) || !compact);
        if (word.length >= 2 &&
            (!burmeseOnly || checkBurmese) &&
            geometry != InkGeometry.review &&
            (bounds.width >= bounds.height * 1.6 ||
                choices.isEmpty ||
                mixed.isNotEmpty)) {
          final parts = await _splitReading(
            word,
            recognize,
            broaden: choices.isEmpty || mixed.isNotEmpty,
            whole: checkEnglish || checkBurmese ? choices.single : null,
            singleModel: burmeseOnly,
          );
          if (parts.length == 1 && parts.single.options.isNotEmpty) {
            accepted.add(parts.single);
            continue;
          }
          final verifiedPair = (checkEnglish || checkBurmese) &&
              parts.length == 2 &&
              parts.every((part) =>
                  SmartInk.script(part.text) == (checkBurmese ? 'my' : 'en'));
          final weakSplit =
              choices.length == 1 &&
              mixed.isEmpty &&
              parts.any(
                (part) =>
                    SmartInk.isLetter(part.text) ||
                    (!verifiedPair && choices.contains(part.text)),
              );
          if (parts.isNotEmpty && !weakSplit) {
            final kept = parts
                .where(
                  (part) =>
                      language == 'auto' ||
                      SmartInk.script(part.text) == language,
                )
                .toList();
            accepted.addAll(kept);
            for (final part in kept) {
              if (SmartInk.script(part.text) == 'en') {
                enContext = appendContext(enContext, part.text);
              } else {
                myContext = appendContext(myContext, part.text);
              }
            }
            continue;
          }
        }
        if (mixed.isNotEmpty) continue;
        if (checkBurmese && bounds.width > bounds.height * 2) {
          // Joined cursive can lack a pen lift. If a candidate contains
          // additional words, let the writer choose before moving any ink.
          final text = choices.single;
          final longer = <String>{};
          for (final pass in [first, ?second]) {
            for (final raw in (pass['my'] ?? const <String>[]).take(3)) {
              final candidate = SmartInk.normalize(raw);
              // Myanmar words need not be separated by spaces. A vowel
              // sign added to the same syllable is not a second word.
              final extendsWord = (candidate.startsWith(text) ||
                      candidate.endsWith(text)) &&
                  RegExp(r'[က-ဪဿ]')
                      .allMatches(candidate.replaceFirst(text, ''))
                      .length >= 2;
              if ((extendsWord ||
                      (candidate.contains(' ') &&
                          candidate.split(' ').contains(text))) &&
                  RegExp(r'^[က-႟ꩠ-ꩿꧠ-꧿ ]+$').hasMatch(candidate)) {
                longer.add(candidate);
              }
            }
          }
          if (longer.isNotEmpty || SmartInk.isLetter(text)) {
            accepted.add(RecognizedHandwritingLine(
              text: '',
              options: [...longer, text],
              bounds: bounds,
              strokes: word,
            ));
            continue;
          }
        }
        if (checkEnglish && bounds.width > 4 * bounds.height) {
          // A continuous cursive stroke cannot be split at a pen lift.
          // Surface a longer phrase containing the proposed word, or a
          // very short reading of a wide span, before replacing any ink.
          final text = choices.single;
          final key = text.toLowerCase().replaceFirst(RegExp(r'[.,!?:;]$'), '');
          final alternatives = <String>{};
          for (final pass in [first, ?second]) {
            for (final raw in (pass['en'] ?? const <String>[]).take(3)) {
              final phrase = SmartInk.normalize(raw);
              final words = phrase.toLowerCase().split(' ');
              if (words.length > 1 &&
                  words.contains(key) &&
                  !SmartInk.hasMath(phrase) &&
                  RegExp(r"^[a-zA-Z '-]+[.,!?:;]?$").hasMatch(phrase)) {
                alternatives.add(phrase);
              }
            }
          }
          if (alternatives.isNotEmpty ||
              bounds.width > bounds.height * key.length * 1.1) {
            accepted.add(RecognizedHandwritingLine(
              text: '',
              options: [...alternatives, text],
              bounds: bounds,
              strokes: word,
            ));
            continue;
          }
        }
        // A competing script still makes the reading uncertain even when
        // the selected language limits which choices we can offer.
        final conflict = choices.length > 1;
        if (language != 'auto' && !burmeseOnly) {
          choices.removeWhere((t) => SmartInk.script(t) != language);
          if (choices.isEmpty &&
              second != null &&
              SmartInk.readingsFromCandidates(first, second).isNotEmpty) {
            continue;
          }
        }
        final reviewOnly = geometry == InkGeometry.review;
        if (reviewOnly) {
          // A vertical line and a closed oval are ambiguous. Only offer
          // corresponding letters, never a model's unrelated word guess.
          choices.removeWhere(
            (text) => !const {'i', 'l', 'o', 'ဝ'}.contains(text.toLowerCase()),
          );
        }
        if (choices.isEmpty && second != null && !reviewOnly) {
          // Keep the original when two passes disagree. Offer plausible
          // alternatives from top-2 candidates of both passes for confirmation.
          final alternatives = <String>{};
          for (final pass in [first, second]) {
            for (int r = 0; r < 2; r++) {
              final slice = {
                for (final e in pass.entries)
                  e.key: r < e.value.length ? e.value[r] : '',
              };
              alternatives.addAll(
                SmartInk.readings(slice, slice, includeLetters: compact),
              );
            }
          }
          if (compact) {
            alternatives.removeWhere((text) => !SmartInk.isLetter(text));
          } else if (language != 'auto') {
            alternatives.clear();
          }
          if (language != 'auto') {
            alternatives.removeWhere((t) => SmartInk.script(t) != language);
          }
          if (alternatives.isNotEmpty) {
            accepted.add(
              RecognizedHandwritingLine(
                text: '',
                options: alternatives.toList(),
                bounds: bounds,
                strokes: word,
              ),
            );
          }
          continue;
        }
        if (choices.isEmpty) continue;
        final review = reviewOnly || conflict;
        accepted.add(
          RecognizedHandwritingLine(
            text: review ? '' : choices.single,
            options: review ? choices : const [],
            bounds: bounds,
            strokes: word,
          ),
        );
        if (!review) {
          final acceptedText = choices.single;
          if (SmartInk.script(acceptedText) == 'en') {
            enContext = appendContext(enContext, acceptedText);
          } else {
            myContext = appendContext(myContext, acceptedText);
          }
        }
      }

      if (mathBounds.isEmpty) {
        results.addAll(accepted);
      } else {
        // Protect math expressions and closely adjacent operands/terms,
        // while keeping clearly separated prose on the same line.
        final pad = lineH * 1.2;
        results.addAll(
          accepted.where((entry) {
            return !mathBounds.any((mb) {
              final gap = math.max(
                entry.bounds.left - mb.right,
                mb.left - entry.bounds.right,
              );
              return gap <= pad;
            });
          }),
        );
      }
      if (language != 'my') {
        final patterns = await _memory.lookup(
          results.skip(resultStart).where(_canResolveCase).map((line) => line.text),
        );
        for (var i = resultStart; i < results.length; i++) {
          final entry = results[i];
          results[i] = _resolveCase(entry, evidence[entry.strokes] ?? const [], patterns);
        }
      }
    }
    return results;
  }

  // Check whether a whole-group reading accounts for only one word, then
  // search for a sequence of alternating scripts without requiring spaces.
  // Keep original capture order inside each spatial interval, including marks
  // added late. Cache interval readings and bound work on long cursive rows.
  Future<List<RecognizedHandwritingLine>> _splitReading(
    List<InkStroke> word,
    Future<_Reading> Function(List<InkStroke>) recognize, {
    required bool broaden,
    required String? whole,
    required bool singleModel,
  }) async {
    final sorted = [...word]
      ..sort((a, b) => a.bounds.center.dx.compareTo(b.bounds.center.dx));
    final rects = [
      for (final s in sorted) HandwritingRecognizer.boundsOfStrokes([s]),
    ];
    final h = HandwritingRecognizer.boundsOfStrokes(word).height;
    if (h < 6) return [];
    final ranked = <(int, double)>[];
    final suffix = List<Rect>.of(rects);
    for (var i = suffix.length - 2; i >= 0; i--) {
      suffix[i] = suffix[i].expandToInclude(suffix[i + 1]);
    }
    // A space isn't required. Rank changes in local stroke proportions,
    // pen timing and direction as well as gaps. Scores only determine which
    // intervals to try, never which language to assign to them.
    double rhythm(int i) {
      final previous = sorted[i - 1], next = sorted[i];
      final pause =
          next.points.first.timestampMs - previous.points.last.timestampMs;
      final delay = (pause / 600).clamp(0.0, 1.0);
      final a = rects[i - 1], b = rects[i];
      final heightShift = (a.height - b.height).abs() / h;
      final widthShift = (a.width - b.width).abs() / h;
      double bend(InkStroke stroke) {
        final points = stroke.points;
        var length = 0.0;
        for (var j = 1; j < points.length; j++) {
          length += (points[j].offset - points[j - 1].offset).distance;
        }
        return length == 0
            ? 0
            : 1 - (points.last.offset - points.first.offset).distance / length;
      }

      final directionShift = (bend(previous) - bend(next)).abs();
      return .35 * delay +
          .85 * heightShift +
          .28 * widthShift +
          .4 * directionShift;
    }

    final wordCuts = <int>{};
    var possibleGap = false;
    var left = rects.first;
    for (var i = 1; i < sorted.length; i++) {
      final right = suffix[i];
      final gap = right.left - left.right;
      if (gap >= -h * .18 &&
          left.height >= h * .35 &&
          right.height >= h * .35 &&
          left.width >= h * .16 &&
          right.width >= h * .16) {
        final centerBonus = math.min(i, sorted.length - i) / sorted.length;
        ranked.add((i, .6 * gap / h + rhythm(i) + .08 * centerBonus));
        // Exclude dots and isolated stems. Two cursive words can each
        // consist of a single pen stroke, so stroke count is not enough.
        if (whole != null &&
            math.min(left.width, right.width) >= h * .8 &&
            math.min(left.height, right.height) >= h * .45) {
          wordCuts.add(i);
          if (gap >= h * .24) possibleGap = true;
        }
      }
      left = left.expandToInclude(rects[i]);
    }
    ranked.sort((a, b) => b.$2.compareTo(a.$2));
    final cuts = ranked.take(broaden ? 12 : 6).map((c) => c.$1).toList();
    final cache = <(int, int), RecognizedHandwritingLine?>{};
    Future<RecognizedHandwritingLine?> segment(int start, int end) async {
      final key = (start, end);
      if (cache.containsKey(key)) return cache[key];
      // Limit speculative native calls on dense input, keeping room for
      // several switches per line even when the whole-word guess failed.
      if (cache.length >= 32) return null;
      cache[key] = null;
      final ids = sorted.sublist(start, end).toSet();
      final ink = word.where(ids.contains).toList();
      final b = HandwritingRecognizer.boundsOfStrokes(ink);
      if (b.height < h * .35 ||
          b.width < h * .16 ||
          !SmartInk.possibleWord(ink)) {
        return null;
      }
      final result = await recognize(ink);
      final values = SmartInk.readingsFromCandidates(
        result.first,
        result.second ?? result.first,
        includeLetters: b.width <= b.height * 1.5,
      );
      if (values.length != 1) return null;
      return cache[key] = RecognizedHandwritingLine(
        text: values.single,
        bounds: b,
        strokes: ink,
      );
    }

    bool different(RecognizedHandwritingLine a, RecognizedHandwritingLine b) =>
        SmartInk.script(a.text) != SmartInk.script(b.text);
    final n = word.length;
    if (whole != null) {
      // A model may return exactly the same prefix for both the entire
      // phrase and its left half. Never assign that prefix to both halves.
      String key(String text) => SmartInk.normalize(text)
          .toLowerCase()
          .replaceFirst(RegExp(r'[.,!?:;၊။]$'), '');
      final expected = key(whole);
      final myanmar = SmartInk.script(whole) == 'my';
      var incomplete = possibleGap;
      for (final cut in cuts.where(wordCuts.contains)) {
        final a = await segment(0, cut);
        final b = await segment(cut, n);
        final matchesLeft = a != null && key(a.text) == expected;
        final matchesRight = b != null && key(b.text) == expected;
        if (!matchesLeft && !matchesRight) continue;
        // Myanmar reduplications often produce the same reading on both
        // probes. Without a word-sized gap this is not evidence of loss.
        if (myanmar && matchesLeft && matchesRight && !possibleGap) continue;
        incomplete = true;
        if (a != null && b != null && !different(a, b) &&
            matchesLeft != matchesRight &&
            !SmartInk.isLetter(a.text) && !SmartInk.isLetter(b.text)) {
          return [a, b];
        }
      }
      if (incomplete) {
        return [
          RecognizedHandwritingLine(
            text: '',
            options: [whole],
            bounds: HandwritingRecognizer.boundsOfStrokes(word),
            strokes: word,
          ),
        ];
      }
    }
    if (singleModel) return [];
    for (final cut in cuts) {
      final a = await segment(0, cut);
      if (a == null) continue;
      final b = await segment(cut, n);
      if (b != null && different(a, b)) return [a, b];
    }
    // Breadth first: use as few script changes as the readings support.
    // Each state is a cut position and the preceding script.
    final queue = <(int, List<RecognizedHandwritingLine>)>[(0, [])];
    final visited = <(int, String)>{};
    for (var k = 0; k < queue.length; k++) {
      final (start, path) = queue[k];
      for (final end in [n, ...cuts]) {
        if (end <= start || (start == 0 && end == n)) continue;
        final item = await segment(start, end);
        if (item == null || (path.isNotEmpty && !different(path.last, item))) {
          continue;
        }
        if (!visited.add((end, SmartInk.script(item.text)))) continue;
        final next = [...path, item];
        if (end == n) return next;
        queue.add((end, next));
      }
    }
    return [];
  }

  Future<List<String>> _recognizeCandidatesWithDigitalInk({
    required Map<String, double> scores,
    required digital_ink.DigitalInkRecognizer recognizer,
    required List<InkStroke> line,
    required Rect bounds,
    required String preContext,
    bool useWritingArea = true,
    bool propagateFailure = false,
    int maxCandidates = 5,
  }) async {
    try {
      final ink = digital_ink.Ink();
      final pad = math.max(12.0, math.min(bounds.height * 0.25, 48.0));
      final ox = bounds.left - pad;
      final oy = bounds.top - pad;
      int? baseT;
      int lastT = 0;

      for (final s in line) {
        if (s.points.isEmpty) continue;
        final dStroke = digital_ink.Stroke();
        final pts = s.points;
        double? prevX;
        double? prevY;
        bool firstPointInStroke = true;

        for (int i = 0; i < pts.length; i++) {
          final p = pts[i];
          final isLast = i == pts.length - 1;
          // Drop consecutive exact duplicate stylus-hold points (keep endpoints).
          if (!firstPointInStroke &&
              !isLast &&
              pts.length > 2 &&
              p.x == prevX &&
              p.y == prevY) {
            continue;
          }

          final rawT = p.timestampMs;
          int t;
          if (rawT > 0) {
            baseT ??= rawT;
            final rel = rawT - baseT;
            if (ink.strokes.isEmpty && firstPointInStroke) {
              t = 0;
            } else if (rel > lastT) {
              final maxGap = firstPointInStroke ? 5000 : 2000;
              t = lastT + math.min(rel - lastT, maxGap);
            } else {
              t = lastT + (firstPointInStroke ? 120 : 16);
            }
          } else {
            t = ink.strokes.isEmpty && firstPointInStroke
                ? 0
                : lastT + (firstPointInStroke ? 120 : 16);
          }
          lastT = t;
          prevX = p.x;
          prevY = p.y;
          firstPointInStroke = false;

          dStroke.points.add(
            digital_ink.StrokePoint(
              x: (p.x - ox).toDouble(),
              y: (p.y - oy).toDouble(),
              t: t,
            ),
          );
        }
        if (dStroke.points.isNotEmpty) {
          ink.strokes.add(dStroke);
        }
      }

      if (ink.strokes.isEmpty) return const [];

      final context = digital_ink.DigitalInkRecognitionContext(
        preContext: preContext.isEmpty ? null : preContext,
        writingArea: digital_ink.WritingArea(
          width: math.max(40.0, bounds.width + pad * 2),
          height: math.max(40.0, bounds.height + pad * 2),
        ),
      );

      final candidates = await recognizer
          .recognize(ink, context: useWritingArea ? context : null)
          .timeout(const Duration(seconds: 6));
      final unique = <String>[];
      final seen = <String>{};
      for (final c in candidates) {
        final cleaned = c.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (cleaned.isNotEmpty && seen.add(cleaned)) {
          scores[cleaned] = c.score.isFinite ? c.score : 0;
          unique.add(cleaned);
          if (unique.length >= maxCandidates) break;
        }
      }
      return unique;
    } catch (_) {
      if (propagateFailure) rethrow;
      return const [];
    }
  }

  Future<String> recognizePageText({
    required String notebookId,
    required NotePage page,
    String languageCode = 'en',
  }) async {
    final inkStrokes = HandwritingRecognizer.filterInkStrokes(page.strokes);

    if (!isSupported) {
      if (languageCode != 'en') return page.searchableText.trim();
      final strokeText = HandwritingRecognizer.recognizeStrokes(inkStrokes);
      if (strokeText.isNotEmpty) {
        return strokeText;
      }
      return page.searchableText.trim();
    }

    final recognizedSections = <String>[];

    // 1. Handwriting strokes (Digital Ink Recognition primary -> Vision OCR)
    if (inkStrokes.isNotEmpty) {
      final lines = await recognizeHandwritingLines(
        strokes: inkStrokes,
        languageCode: languageCode,
      );
      final lineTexts = lines
          .map((l) => l.text.trim())
          .where((t) => t.isNotEmpty)
          .toList();
      if (lineTexts.isNotEmpty) {
        recognizedSections.add(lineTexts.join('\n'));
      }
    }

    // 2. Inserted images & PDF background via ML Kit Text Recognition
    if (page.images.isNotEmpty || page.pdfBackgroundFile != null) {
      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      try {
        Future<String> recognizeFile(File file) async {
          if (!await file.exists()) return '';
          try {
            final inputImage = InputImage.fromFilePath(file.path);
            final recognized = await recognizer.processImage(inputImage);
            return recognized.text.trim();
          } catch (_) {
            return '';
          }
        }

        for (final imgEl in page.images) {
          final assetFile = await _storage.getAssetFile(
            notebookId,
            imgEl.imageFileName,
          );
          final imgText = await recognizeFile(assetFile);
          if (imgText.isNotEmpty) {
            recognizedSections.add(imgText);
          }
        }

        if (page.pdfBackgroundFile != null) {
          final pdfAsset = await _storage.getAssetFile(
            notebookId,
            page.pdfBackgroundFile!,
          );
          final pdfText = await recognizeFile(pdfAsset);
          if (pdfText.isNotEmpty) {
            recognizedSections.add(pdfText);
          }
        }
      } finally {
        await recognizer.close();
      }
    }

    final combined = recognizedSections
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .join('\n\n')
        .trim();

    if (combined.isEmpty && inkStrokes.isNotEmpty) {
      return HandwritingRecognizer.recognizeStrokes(inkStrokes);
    }
    return combined;
  }

  Future<String> _recognizeHandwrittenLineVision({
    required List<InkStroke> line,
    required Rect bounds,
    required Future<String> Function(Uint8List pngBytes) recognizeBytes,
  }) async {
    if (bounds.isEmpty && line.length == 1 && line.first.points.length <= 2) {
      return '';
    }

    final lineHeight = math.max(18.0, bounds.height);
    final scale = (110.0 / lineHeight).clamp(0.85, 4.5);

    const variants = <_OcrStyleVariant>[
      _OcrStyleVariant(shearX: 0.0, strokeWidth: 3.8),
      _OcrStyleVariant(shearX: -0.28, strokeWidth: 3.8),
      _OcrStyleVariant(shearX: 0.24, strokeWidth: 3.8),
      _OcrStyleVariant(shearX: 0.0, strokeWidth: 6.2),
      _OcrStyleVariant(shearX: 0.0, strokeWidth: 2.2),
    ];

    String bestText = '';
    int bestScore = -1;

    for (int i = 0; i < variants.length; i++) {
      final v = variants[i];
      final png = await PageExportRenderer.renderStrokesForOcr(
        strokes: line,
        bounds: bounds,
        scale: scale,
        padding: 36.0,
        shearX: v.shearX,
        strokeWidthOverride: v.strokeWidth / math.max(1.0, scale * 0.55),
      );
      final raw = await recognizeBytes(png);
      final cleaned = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
      final score = _scoreOcrCandidate(cleaned);
      if (score > bestScore) {
        bestScore = score;
        bestText = cleaned;
      }
      if (i == 0 && score >= 8) {
        break;
      }
    }

    return bestText;
  }

  int _scoreOcrCandidate(String text) {
    if (text.isEmpty) return 0;
    int alnum = 0;
    int junk = 0;
    for (final unit in text.codeUnits) {
      final isLetter =
          (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122);
      final isDigit = unit >= 48 && unit <= 57;
      if (isLetter || isDigit) {
        alnum++;
      } else if (unit != 32 &&
          unit != 46 &&
          unit != 44 &&
          unit != 45 &&
          unit != 63 &&
          unit != 33 &&
          unit != 39 &&
          unit != 58 &&
          unit != 59) {
        junk++;
      }
    }
    if (alnum == 0) return 0;
    return alnum * 3 - junk * 2 + (text.contains(' ') ? 2 : 0);
  }
}

class _OcrStyleVariant {
  const _OcrStyleVariant({required this.shearX, required this.strokeWidth});

  final double shearX;
  final double strokeWidth;
}
