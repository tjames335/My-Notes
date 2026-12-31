import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/enums.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/models/note_page.dart';
import 'package:my_notes/models/study_models.dart';
import 'package:my_notes/services/case_memory.dart';
import 'package:my_notes/services/handwriting_recognizer.dart';
import 'package:my_notes/services/storage_service.dart';
import 'package:sqlite3/sqlite3.dart';

InkStroke stroke(int n) => InkStroke(
  id: 'ink$n',
  tool: PenToolType.fountain,
  colorValue: 1,
  width: 2,
  points: [
    StrokePoint(x: n * 30.0, y: 0),
    StrokePoint(x: n * 30.0 + 10, y: 32),
    StrokePoint(x: n * 30.0 + 20, y: 0),
  ],
);

class _FlakyStorage extends StorageService {
  _FlakyStorage(Directory root) : super(customRootDir: root);
  bool fail = false;
  @override
  Future<({Map<String, dynamic> shapes, bool hasWords})>
  openCaseMemory() async {
    if (fail) {
      fail = false;
      throw const FileSystemException('Temporary startup failure');
    }
    return super.openCaseMemory();
  }
}

void main() {
  late Directory dir;
  late _FlakyStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('case-regression-');
    storage = _FlakyStorage(dir);
  });
  tearDown(() async {
    await storage.close();
    await dir.delete(recursive: true);
  });

  test('memory cannot force happY onto a distinct lowercase y', () {
    final profile = LetterCaseProfile();
    final ink = List.generate(5, stroke);
    expect(profile.learn(ink, 'happy', 'happY'), isTrue);
    final other = [
      ...ink.take(4),
      stroke(4).copyWith(
        points: const [
          StrokePoint(x: 120, y: 12),
          StrokePoint(x: 129, y: 31),
          StrokePoint(x: 139, y: 12),
          StrokePoint(x: 128, y: 48),
          StrokePoint(x: 121, y: 49),
        ],
      ),
    ];
    for (final word in ['happy', 'Happy', 'HAPPY']) {
      final result = CaseEvidence(profile, word, [
        {word: 0},
      ]).decide(other);
      final baseline = CaseEvidence(LetterCaseProfile(), word, [
        {word: 0},
      ]).decide(other);
      if (word == 'happy') expect(result.text, 'happy');
      expect(result.text, baseline.text);
      expect(result.options, baseline.options);
    }
    final joined = CaseEvidence(profile, 'happy', [
      {'happy': 0},
    ]).decide([stroke(0)]);
    expect(joined.options, ['happy', 'happY']);
  });

  test('compounds are independent, including curly apostrophes', () {
    final profile = LetterCaseProfile();
    final ink = [stroke(0)];
    expect(profile.learn(ink, "o'neil wi-fi", "O'Neil Wi-Fi"), isTrue);
    expect(CaseEvidence(profile, 'o’neil wi-fi', []).decide(ink).options, [
      'o’neil wi-fi',
      'O’Neil Wi-Fi',
    ]);
    expect(
      CaseEvidence(profile, 'neil wi fi', []).decide(ink).text,
      'neil wi fi',
    );
    expect(
      LetterCaseProfile.wordKeys("O'Neil").single,
      LetterCaseProfile.wordKeys('o’neil').single,
    );
  });

  test(
    'spelling edits retain restore ink without labeling unrelated shapes',
    () async {
      final box = TextElement(
        id: '1',
        x: 0,
        y: 0,
        text: 'cat',
        originalInk: List.generate(3, stroke),
      );
      final legacy = TextElement.fromJson(box.toJson()..remove('inkMatchesText'));
      expect(legacy.inkMatchesText, isFalse);
      expect(TextElement.fromJson(box.toJson()).inkMatchesText, isTrue);
      final edited = TextElement.fromJson(box.copyWith(text: 'dog').toJson());
      expect(edited.inkMatchesText, isFalse);
      expect(edited.originalInk.length, 3);
      expect(box.copyWith(text: 'Cat').inkMatchesText, isTrue);
      final memory = CaseMemory(storage);
      expect(
        await memory.learn(
          edited.originalInk,
          'dog',
          'Dog',
          learnShapes: edited.inkMatchesText,
        ),
        isTrue,
      );
      expect((await storage.openCaseMemory()).shapes, isEmpty);
      expect((await memory.lookup(['dog']))!.values, ['100']);
    },
  );

  test(
    'startup retry keeps existing words and saves new corrections',
    () async {
      final ink = [stroke(0)];
      await CaseMemory(storage).learn(ink, 'one', 'One');
      storage.fail = true;
      final memory = CaseMemory(storage);
      await memory.prepare();
      expect(await memory.learn(ink, 'two', 'TWO'), isTrue);
      await storage.close();
      final restart = CaseMemory(storage);
      await restart.prepare();
      expect(
        (await restart.lookup(['one two']))!.values,
        unorderedEquals(['100', '111']),
      );
    },
  );

  test(
    'immediate undo and redo restore words and shapes even after reopening',
    () async {
      final memory = CaseMemory(storage);
      final ink = List.generate(2, stroke);
      await memory.learn(ink, 'ab', 'aB');
      final before = await storage.openCaseMemory();
      final edit = CaseEdit();
      final learned = memory.learn(ink, 'aB', 'Ab', edit: edit);
      final undone = memory.restore(edit, redo: false);
      expect(await learned, isTrue);
      expect(await undone, isTrue);
      expect((await storage.openCaseMemory()).shapes, before.shapes);
      expect((await memory.lookup(['ab']))!.values, ['01']);
      expect(await memory.restore(edit, redo: true), isTrue);
      await storage.close();
      final restarted = CaseMemory(storage);
      await restarted.prepare();
      expect((await restarted.lookup(['ab']))!.values, ['10']);
      expect((await storage.openCaseMemory()).shapes.keys, contains('A'));
      await memory.reset();
      await memory.restore(edit, redo: false);
      expect((await storage.openCaseMemory()).hasWords, isFalse);
      expect((await storage.openCaseMemory()).shapes, isEmpty);
    },
  );

  test('restore, erase and correct the intended occurrence in place', () {
    final ink = List.generate(4, stroke);
    final words = ['cat', 'catalog', 'cat', 'day'];
    final entries = [
      for (final (i, word) in words.indexed)
        InkConversion(word, {ink[i].id}, [stroke(i + 10)], ink[i].points.first),
    ];
    final page = NotePage(
      id: 'p',
      strokes: ink,
      conversions: entries,
      ocrText: 'legacy cat catalog cat day',
    );
    expect(
      page.restoreConversion(entries.first).ocrText,
      'legacy catalog cat day',
    );
    expect(
      page.copyWith(strokes: [ink[1], ink[3]]).ocrText,
      'legacy catalog day',
    );
    expect(
      page.editConversionText({entries.first: 'Cat'}),
      'legacy Cat catalog cat day',
    );
    expect(
      page.editConversionText({entries[2]: 'CAT'}),
      'legacy cat catalog CAT day',
    );
  });

  test(
    'adjacent Auto boxes match phrases on saved and previously indexed pages',
    () async {
      TextElement box(String text, double x, double y) => TextElement(
        id: text,
        x: x,
        y: y,
        width: 55,
        height: 20,
        text: text,
        originalInk: [stroke(0)],
      );
      final page = NotePage(
        id: 'p',
        textBoxes: [
          box('day', 70, 11),
          box('happY', 10, 10),
          box('later', 100, 55),
        ],
      );
      expect(page.searchableText.trim(), 'happY day\nlater');
      await storage.saveNotebook(
        Notebook(
          id: 'book',
          title: 'Title',
          createdAtMs: 1,
          updatedAtMs: 1,
          pages: [page],
        ),
      );
      await storage.close();
      final db = sqlite3.open('${dir.path}/notes.db');
      try {
        db.execute("UPDATE search SET body=? WHERE page='p'", [
          'day\nhappy\nlater\n',
        ]);
      } finally {
        db.close();
      }
      expect(await storage.searchPages('Happy day'), {'book'});
      expect(await storage.searchPages('day later'), isEmpty);
      await storage.close();
      expect(await storage.searchPages('happy DAY'), {'book'});
    },
  );
}
