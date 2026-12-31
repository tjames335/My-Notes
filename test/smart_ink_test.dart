import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/enums.dart';
import 'package:my_notes/models/app_settings.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/services/smart_ink.dart';

void main() {
  InkStroke stroke(String id, List<(double, double)> xy) => InkStroke(
    id: id,
    tool: PenToolType.fountain,
    colorValue: 0xff123456,
    width: 3,
    points: [for (final p in xy) StrokePoint(x: p.$1, y: p.$2)],
  );

  test('protection defaults on for new and existing users and saves off', () {
    expect(AppSettings().smartInkProtection, isTrue);
    expect(AppSettings.fromJson({}).smartInkProtection, isTrue);
    final off = AppSettings()
        .copyWith(smartInkProtection: false)
        .copyWith(shapeHoldSnap: false);
    expect(AppSettings.fromJson(off.toJson()).smartInkProtection, isFalse);
  });

  test(
    'protected readings preserve ties for review and reject foreign scripts',
    () {
      List<String> pair(String en, String my) {
        final readings = {'en': en, 'my': my};
        return SmartInk.readings(readings, readings);
      }

      expect(pair('Notes', 'မြန်မာစာ'), ['Notes', 'မြန်မာစာ']);
      expect(pair('English', 'အ'), ['English']);
      expect(pair('x', 'မြန်မာစာ'), ['မြန်မာစာ']);
      for (final input in ['ไทย', '中文', '日本語', 'abc中', 'x=3', 'E=mc²']) {
        expect(pair(input, 'မြန်မာစာ'), isEmpty);
        expect(pair('Notes', input), isEmpty);
      }
      expect(pair('O', 'က'), ['O', 'က']);
      expect(pair('777', '၁၂၃'), isEmpty);
      expect(pair('OK', ''), ['OK']);
      expect(pair('', 'မေ'), ['မေ']);
      expect(pair('', 'ကခ'), ['ကခ']);
      expect(pair('', 'က်္'), isEmpty);
      expect(pair('aaa', 'ကိိ'), ['aaa']);
    },
  );

  test('bars, plus, lines, boxes and scribbles are protected', () {
    final bar = stroke('a', [(0, 20), (35, 20)]);
    expect(SmartInk.possibleWord([bar]), isFalse);
    expect(
      SmartInk.words([bar, bar.translate(0, 10).copyWith(id: 'b')]),
      isEmpty,
    );
    expect(
      SmartInk.words([
        bar,
        stroke('b', [(17, 3), (17, 37)]),
      ]),
      isEmpty,
    );
    expect(
      SmartInk.possibleWord([
        stroke('box', [
          (0, 0),
          (40, 0),
          (80, 0),
          (80, 20),
          (80, 40),
          (40, 40),
          (0, 40),
          (0, 20),
          (0, 0),
        ]),
      ]),
      isFalse,
    );
    expect(
      SmartInk.possibleWord([
        stroke('scribble', [
          for (int i = 0; i < 70; i++)
            (i.isOdd ? 80.0 : 0.0, (i % 40).toDouble()),
        ]),
      ]),
      isFalse,
    );
  });

  test('saved original ink follows moved text and gets fresh IDs', () {
    final ink = stroke('raw', [(12, 14), (22, 34)]);
    final box = TextElement(
      id: 'box',
      x: 10,
      y: 10,
      text: 'Notes',
      originalInk: [ink.translate(-10, -10)],
    );
    final saved = TextElement.fromJson(jsonDecode(jsonEncode(box.toJson())));
    final original = saved.copyWith(x: 50).restoreInk(() => 'fresh').single;
    expect(original.id, 'fresh');
    expect(original.points.first.x, 52);
    expect(original.points.last.y, 34);
    expect(original.colorValue, ink.colorValue);
    expect(
      const TextElement(id: 'legacy', x: 0, y: 0).toJson(),
      isNot(contains('originalInk')),
    );
  });

  test('mixedReadings preserves spaces when passes differ only by spacing', () {
    expect(
      SmartInk.mixedReadings(
        {'en': 'Helloမြန်မာ'},
        {'en': 'Hello မြန်မာ'},
      ),
      ['Hello မြန်မာ'],
    );
    expect(
      SmartInk.mixedReadings(
        {'en': 'Hello မြန်မာ'},
        {'en': 'Helloမြန်မာ'},
      ),
      ['Hello မြန်မာ'],
    );
    expect(
      SmartInk.spaceScriptTransitions('Helloမြန်မာစာ'),
      'Hello မြန်မာစာ',
    );
    expect(
      SmartInk.spaceScriptTransitions('မြန်မာ။Hello'),
      'မြန်မာ။ Hello',
    );
  });

  test('readings prefers candidate with more preserved word spaces', () {
    expect(
      SmartInk.readings(
        {'en': 'I amhappy'},
        {'en': 'I am happy'},
      ),
      ['I am happy'],
    );
  });

  test('words sorts strokes by unpadded bounds regardless of stroke width', () {
    final narrow = stroke('a', [(20, 10), (30, 40)]).copyWith(width: 2);
    final thick = stroke('b', [(22, 10), (32, 40)]).copyWith(width: 20);
    final far = stroke('c', [(90, 10), (105, 40)]).copyWith(width: 2);
    final groups = SmartInk.words([far, thick, narrow], protection: false);
    expect(groups, hasLength(2));
    expect(groups.first.map((s) => s.id).toSet(), {'a', 'b'});
    expect(groups.last.map((s) => s.id), ['c']);
  });

  test('readingsFromCandidates uses ranked top-3 consensus without relaxing vetoes', () {
    // Recovers valid word agreed upon in top-3 when top-1 disagrees
    expect(
      SmartInk.readingsFromCandidates(
        {'en': ['teb', 'the', 'tho'], 'my': ['']},
        {'en': ['the', 'thy'], 'my': ['']},
      ),
      ['the'],
    );
    // Exact rank-sum tie abstains safely
    expect(
      SmartInk.readingsFromCandidates(
        {'en': ['tea', 'the'], 'my': ['']},
        {'en': ['the', 'tea'], 'my': ['']},
      ),
      isEmpty,
    );
    // Top-1 math or foreign script still vetoes immediately
    expect(
      SmartInk.readingsFromCandidates(
        {'en': ['x=2', 'hello'], 'my': ['']},
        {'en': ['hello', 'x=2'], 'my': ['']},
      ),
      isEmpty,
    );
    expect(
      SmartInk.readingsFromCandidates(
        {'en': ['日本語', 'hello'], 'my': ['']},
        {'en': ['hello'], 'my': ['']},
      ),
      isEmpty,
    );
    // Mixed top-3 consensus works
    expect(
      SmartInk.mixedReadingsFromCandidates(
        {'en': ['noise', 'Hello မြန်မာ'], 'my': ['']},
        {'en': ['Helloမြန်မာ', 'noise'], 'my': ['']},
      ),
      ['Hello မြန်မာ'],
    );
  });

  test('spacing is independent of pass order and vowel content', () {
    for (final (a, b, expected) in [
      ('PHD', 'P H D', 'PHD'),
      ('AEI', 'A E I', 'AEI'),
      ('I am', 'Iam', 'I am'),
      ('My Notes', 'MyNotes', 'My Notes'),
    ]) {
      for (final (first, second) in [(a, b), (b, a)]) {
        expect(SmartInk.readings({'en': first}, {'en': second}), [expected]);
        expect(SmartInk.readingsFromCandidates(
          {'en': ['one', first]}, {'en': ['two', second]},
        ), [expected]);
      }
    }
  });

  test('rank three only fills a missing usable prediction', () {
    List<String> read(List<String> a, List<String> b) =>
        SmartInk.readingsFromCandidates({'en': a}, {'en': b});
    for (final (a, b, expected) in [
      (['Cat', 'Dog'], ['Red', 'Blue', 'Cat'], <String>[]),
      (['Cat', 'Dog'], ['Red', '123', 'Cat'], ['Cat']),
      (['Cat', 'Dog'], ['Red', 'Dog', 'Cat'], ['Dog']),
      (['Cat', 'Dog'], ['Dog', 'Cat'], <String>[]),
    ]) {
      expect(read(a, b), expected);
      expect(read(b, a), expected);
    }
    expect(SmartInk.mixedReadingsFromCandidates(
      {'en': ['Hello စာ']}, {'en': ['Red', 'Blue', 'Hello စာ']},
    ), isEmpty);
    expect(SmartInk.mixedReadingsFromCandidates(
      {'en': ['Notes', 'Hello စာ']}, {'en': ['Notes', 'Hello စာ']},
    ), isEmpty);
    expect(SmartInk.mixedReadingsFromCandidates(
      {'en': ['Hello စာ', 'Other စာ']}, {'en': ['Red', 'Hello စာ']},
    ), ['Hello စာ']);
  });

  test('SmartInk checks repeated letters uniformly and permits punctuation', () {
    for (final valid in ['aaa', 'bbb', 'ccce', 'Dr.', 'Mr.', 'km', 'kg', 'pdf', 'cpu', 'Note:', 'Item;']) {
      expect(
        SmartInk.readings({'en': valid, 'my': ''}, {'en': valid, 'my': ''}),
        [valid],
        reason: valid,
      );
    }
    for (final invalid in ['777', 'x=2']) {
      expect(
        SmartInk.readings({'en': invalid, 'my': ''}, {'en': invalid, 'my': ''}),
        isEmpty,
        reason: invalid,
      );
    }
  });

  test('words dampens extreme height outlier so separate normal words stay split', () {
    final w1 = stroke('w1', [(0, 100), (20, 130)]);
    final w2 = stroke('w2', [(25, 100), (45, 130)]);
    final w3 = stroke('w3', [(70, 100), (90, 130)]);
    final tallOutlier = stroke('tall', [(115, 10), (130, 130)]);
    final groups = SmartInk.words([w1, w2, w3, tallOutlier], protection: false);
    expect(groups.length, greaterThanOrEqualTo(3));
    expect(groups.first.map((s) => s.id).toSet(), {'w1', 'w2'});
    expect(groups[1].map((s) => s.id), ['w3']);
  });

  test('long lines over 200 strokes and wide curved text remain transformable', () {
    final longLine = <InkStroke>[
      for (int i = 0; i < 210; i++)
        stroke('s$i', [
          (i * 12.0, 10.0),
          (i * 12.0 + 4.0, 40.0),
          (i * 12.0 + 8.0, 12.0),
        ]),
    ];
    expect(SmartInk.words(longLine, protection: true), isNotEmpty);
    expect(SmartInk.words(longLine, protection: false), isNotEmpty);

    final wideCurvedWord = stroke('wide', [
      for (int i = 0; i <= 40; i++) (i * 20.0, i.isEven ? 10.0 : 38.0),
    ]);
    expect(SmartInk.geometry([wideCurvedWord]), InkGeometry.word);
    expect(SmartInk.looksLikeFormula([wideCurvedWord]), isFalse);
    expect(SmartInk.words([wideCurvedWord], protection: true), hasLength(1));

    final flatBar = stroke('bar', [(0.0, 20.0), (120.0, 22.0)]);
    expect(SmartInk.looksLikeFormula([flatBar]), isTrue);

    // Unprotected Burmese weak fallback accepts extended chars & punctuation.
    expect(
      SmartInk.readings({'en': '', 'my': 'အခန်း: ၁ (မင်္ဂလာပါ) “စမ်းသပ်”'}, null),
      ['အခန်း: ၁ (မင်္ဂလာပါ) “စမ်းသပ်”'],
    );
  });
}
