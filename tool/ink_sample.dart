import 'package:my_notes/models/enums.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/services/handwriting_recognizer.dart';
import 'package:my_notes/services/ocr_service.dart';

// Approximate coordinates traced from testResult.mp4 at 8.02 s.
// Slanted lines overlap vertically, with a long return to the left edge.
List<InkStroke> recording(double scale) {
  final paths = <List<int>>[
    [134, 514, 139, 470, 147, 425],
    [94, 449, 147, 425, 180, 410],
    [104, 510, 134, 509, 178, 496, 197, 479],
    [
      237,
      474,
      242,
      449,
      254,
      440,
      267,
      437,
      305,
      438,
      283,
      464,
      260,
      484,
      249,
      486,
      237,
      474,
      268,
      484,
      305,
      426,
      309,
      464,
      318,
      477,
      330,
      480,
      350,
      456,
      362,
      426,
      362,
      458,
      385,
      420,
      404,
      407,
      412,
      407,
      419,
      424,
      421,
      452,
      446,
      402,
      458,
      389,
      466,
      386,
      473,
      405,
      474,
      426,
    ],
    [86, 511, 61, 541, 60, 557, 72, 575, 88, 581, 97, 578, 84, 584, 74, 596],
    [
      130,
      530,
      123,
      544,
      120,
      565,
      123,
      572,
      137,
      572,
      154,
      545,
      126,
      583,
      155,
      560,
      174,
      552,
      188,
      553,
      188,
      596,
    ],
    [
      256,
      494,
      226,
      502,
      202,
      524,
      202,
      537,
      219,
      540,
      249,
      533,
      236,
      547,
      226,
      579,
      237,
      592,
      260,
      593,
    ],
    [
      305,
      523,
      294,
      527,
      286,
      548,
      286,
      569,
      293,
      586,
      305,
      588,
      310,
      580,
      303,
      580,
      292,
      585,
    ],
    [
      348,
      518,
      340,
      541,
      340,
      576,
      346,
      586,
      365,
      564,
      381,
      507,
      349,
      576,
      345,
      564,
      360,
      545,
      387,
      532,
      403,
      531,
      416,
      549,
      412,
      580,
      394,
      622,
    ],
    [
      493,
      454,
      472,
      460,
      450,
      488,
      446,
      515,
      481,
      511,
      458,
      529,
      442,
      559,
      444,
      583,
      451,
      597,
      462,
      603,
    ],
  ];
  return [
    for (final (index, xy) in paths.indexed)
      InkStroke(
        id: 's$index',
        tool: PenToolType.fountain,
        colorValue: 0xff000000,
        width: 3,
        points: [
          for (var j = 0; j < xy.length; j += 2)
            StrokePoint(x: (xy[j] - 28) * scale, y: (xy[j + 1] - 345) * scale),
        ],
      ),
  ];
}

typedef Sample = ({String name, List<InkStroke> ink});
Iterable<Sample> samples() sync* {
  final all = recording(1);
  final en = all.take(4).toList();
  final my = all.skip(4).toList();
  yield (name: 'en', ink: en);
  yield (name: 'my', ink: my);
  yield (name: 'two rows', ink: all);
  for (final reverse in [false, true]) {
    final a = reverse ? my : en;
    final b = reverse ? en : my;
    final first = HandwritingRecognizer.boundsOfStrokes(a);
    final second = HandwritingRecognizer.boundsOfStrokes(b);
    for (final gap in [0, 80]) {
      yield (
        name: '${reverse ? "my-en" : "en-my"} gap $gap',
        ink: [
          ...a,
          for (final s in b)
            s.translate(
              first.right + gap - second.left,
              first.center.dy - second.center.dy,
            ),
        ],
      );
    }
  }
}

String report(
  Sample sample,
  String mode,
  List<RecognizedHandwritingLine> lines,
) {
  final converted = lines.where(
    (l) => l.text.trim().isNotEmpty && l.options.isEmpty,
  );
  final ids = converted.expand((l) => l.strokes.map((s) => s.id)).toList();
  final kept = sample.ink.where((s) => !ids.contains(s.id));
  final review = lines.where((l) => l.options.isNotEmpty).length;
  final expected = <String>{};
  final words = <String>[];
  for (final s in sample.ink) {
    final en = const {'s0', 's1', 's2', 's3'}.contains(s.id);
    if (mode != 'auto' && mode != (en ? 'en' : 'my')) continue;
    expected.add(s.id);
    final word = en ? 'I am' : 'မောင်မောင်';
    if (!words.contains(word)) words.add(word);
  }
  final actual = converted.map((l) => l.text).join(' ');
  String compact(String s) => s.replaceAll(RegExp(r'\s+'), '');
  final ok =
      ids.length == expected.length &&
      ids.toSet().containsAll(expected) &&
      compact(actual) == compact(words.join());
  return '${ok ? "MATCH" : "CHECK"} “$actual”  kept [${kept.map((s) => s.id).join(",")}]  Review $review';
}
