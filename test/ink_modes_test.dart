import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset, PointerDeviceKind, Size;
import 'package:flutter/material.dart' show MaterialApp, SizedBox;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/enums.dart';
import 'package:my_notes/models/app_settings.dart';
import 'package:my_notes/models/note_page.dart';
import 'package:my_notes/models/study_models.dart';
import 'package:my_notes/screens/editor_screen.dart';
import 'package:my_notes/widgets/editor/page_elements_layer.dart';
import 'package:my_notes/services/pdf_service.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/services/ocr_service.dart';
import 'package:my_notes/services/case_memory.dart';
import 'package:my_notes/services/handwriting_beautifier.dart';
import 'package:my_notes/services/handwriting_recognizer.dart';
import 'package:my_notes/services/storage_service.dart';
import 'package:sqlite3/sqlite3.dart';

import '../tool/ink_sample.dart' show recording;

enum _DuringRecognition { off, language, protection, undo, undoRedo, switchBack }

class _MobileOcr extends OcrService {
  _MobileOcr([StorageService? storage]) : super(storage ?? StorageService());
  @override
  bool get isSupported => true;
}

class _CountingStorage extends StorageService {
  _CountingStorage(Directory root) : super(customRootDir: root);
  final lookups = <int>[];

  @override
  Future<Map<String, String>> casePatterns(List<String> keys) {
    lookups.add(keys.length);
    return super.casePatterns(keys);
  }
}

class _AutoStorage extends StorageService {
  late NotePage saved;

  @override
  Future<void> saveNotebook(Notebook notebook) async {
    saved = NotePage.fromJson(notebook.pages.single.toJson());
  }
}

class _EditorMemory extends _AutoStorage {
  final patterns = <String, String>{};
  Map<String, dynamic> shapes = {};

  @override
  Future<({Map<String, dynamic> shapes, bool hasWords})> openCaseMemory() async =>
      (shapes: shapes, hasWords: patterns.isNotEmpty);

  @override
  Future<void> saveCaseMemory(Map<String, dynamic>? updated,
      Map<String, String?> changes) async {
    if (updated != null) shapes = updated;
    for (final change in changes.entries) {
      if (change.value == null) {
        patterns.remove(change.key);
      } else {
        patterns[change.key] = change.value!;
      }
    }
  }
}

List<InkStroke> word(double x, double y, [int n = 2]) => [
  for (var i = 0; i < n; i++)
    InkStroke(
      id: '$x-$y-$i',
      tool: PenToolType.fountain,
      colorValue: 0xff000000,
      width: 3,
      points: [
        StrokePoint(x: x + 27 * i, y: y),
        StrokePoint(x: x + 27 * i + 10, y: y + 35),
        StrokePoint(x: x + 27 * i + 22, y: y + 2),
      ],
    ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('google_mlkit_digital_ink_recognizer');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];
  final models = <String>{};
  final missing = <String>{};
  late String Function(String, bool, int) answer;
  late _MobileOcr ocr;
  Completer<void>? recognitionGate;
  List<dynamic> samples = [];
  setUp(() {
    recognitionGate = null;
    ocr = _MobileOcr();
    calls.clear();
    models.clear();
    missing.clear();
    answer = (tag, verify, n) => tag == 'en' ? 'Notes' : 'စာ';
    messenger.setMockMethodCallHandler(channel, (call) async {
      final a = call.arguments as Map;
      final tag = a['model'] as String;
      models.add(tag);
      if (call.method == 'vision#manageInkModels') {
        if (a['task'] == 'check') return !missing.contains(tag);
        return 'failed';
      }
      if (call.method != 'vision#startDigitalInkRecognizer') {
        throw StateError(call.method);
      }
      calls.add(tag);
      if (recognitionGate != null) await recognitionGate!.future;
      samples = a['ink']['strokes'] as List;
      final text = answer(
        tag,
        a['context'] == null,
        (a['ink']['strokes'] as List).length,
      );
      return [
        {'text': text, 'score': 0.0},
      ];
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Auto without protection keeps the top English candidate case', () async {
    for (final top in ['MeT', 'Met']) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'vision#manageInkModels') return true;
        if (call.arguments['model'] != 'en') return [];
        return [
          {'text': top, 'score': 0.0},
          {'text': top == 'Met' ? 'MeT' : 'Met', 'score': 0.1},
        ];
      });
      final lines = await ocr.recognizeHandwritingLines(
        strokes: word(0, 0),
        languageCode: 'auto',
        protection: false,
      );
      expect(lines.single.text, top);
      expect(OcrService.mergeLineSegments(lines).single.text, top);
    }
  });

  test('SQLite preserves legacy words and shapes beyond 512 corrections', () async {
    final root = await Directory.systemTemp.createTemp('case-sqlite-');
    addTearDown(() => root.delete(recursive: true));
    final storage = StorageService(customRootDir: root);
    addTearDown(storage.close);
    final joined = word(0, 0, 1);
    String token(int n) => 'word${String.fromCharCodes([
      97 + n ~/ 676, 97 + n ~/ 26 % 26, 97 + n % 26,
    ])}';
    final words = List.generate(1200, token);
    final legacy = LetterCaseProfile();
    expect(legacy.learn(word(0, 0), 'ab', 'aB'), isTrue);
    final initial = words.take(511).join(' ');
    expect(legacy.learn(joined, initial, initial.toUpperCase()), isTrue);
    await storage.writeLetterShapes(legacy.toJson());
    final reader = _MobileOcr(storage);
    await reader.prepareCaseProfile();
    final extra = words.skip(511).join(' ');
    expect(await reader.learnCaseCorrection(joined, extra, extra.toUpperCase()), isTrue);
    final keys = LetterCaseProfile.wordKeys(words.join(' ')).toList();
    expect((await storage.casePatterns(keys)).length, 1200);
    expect(await reader.learnCaseCorrection(joined, 'WORDAAA', 'Wordaaa'), isTrue);
    await storage.close();

    final db = sqlite3.open('${root.path}/notes.db');
    try {
      final plan = db.select(
        'EXPLAIN QUERY PLAN SELECT digest,pattern FROM case_words WHERE digest IN (?,?)',
        keys.take(2).toList(),
      );
      expect(plan.single['detail'], contains('SEARCH case_words USING PRIMARY KEY'));
      expect(db.select('SELECT count(*) AS n FROM case_words').single['n'], 1201);
    } finally {
      db.close();
    }

    final restarted = _MobileOcr(storage);
    await restarted.prepareCaseProfile();
    expect((await storage.openCaseMemory()).shapes.keys, ['B']);
    var text = words.first;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'vision#manageInkModels') return true;
      if (call.arguments['model'] != 'en') return [];
      return [{'text': text, 'score': 0.0}];
    });
    for (final mode in ['en', 'auto']) {
      for (final i in [0, 1, 510, 511, 1199]) {
        text = words[i];
        final result = await restarted.recognizeHandwritingLines(
          strokes: joined, languageCode: mode,
        );
        expect(result.single.options, [text, i == 0 ? 'Wordaaa' : text.toUpperCase()]);
      }
    }
    await restarted.resetCaseProfile();
    await storage.close();
    expect((await storage.openCaseMemory()).hasWords, isFalse);
    expect(await storage.readLetterShapes(), isEmpty);
    expect(await storage.casePatterns(keys), isEmpty);
  });

  test('case lookups batch misses and evict only cached copies', () async {
    final root = await Directory.systemTemp.createTemp('case-cache-');
    addTearDown(() => root.delete(recursive: true));
    final storage = _CountingStorage(root);
    addTearDown(storage.close);
    final memory = CaseMemory(storage);
    final ink = word(0, 0, 1);
    expect(await memory.learn(ink, 'phd', 'PhD'), isTrue);
    final key = LetterCaseProfile.wordKeys('phd').single;
    final first = await memory.lookup(['phd test', 'TEST unknown']);
    expect(first, {key: '101'});
    expect(storage.lookups, [2]);
    expect(await memory.lookup(['test phd unknown']), first);
    expect(storage.lookups, [2]);
    final more = List.generate(300, (i) =>
        String.fromCharCodes([97 + i ~/ 26, 97 + i % 26]));
    await memory.lookup(more);
    expect(await memory.lookup(['phd']), first);
    expect(storage.lookups, [2, 300, 1]);
    expect(await memory.learn(ink, 'phd phd', 'PhD phd'), isTrue);
    expect(await memory.lookup(['phd']), isEmpty);
    expect(await storage.casePatterns([key]), isEmpty);
  });

  test('interrupted import rolls back and retries the legacy profile', () async {
    final root = await Directory.systemTemp.createTemp('case-rollback-');
    addTearDown(() => root.delete(recursive: true));
    final storage = StorageService(customRootDir: root);
    addTearDown(storage.close);
    final legacy = LetterCaseProfile();
    legacy.learn(word(0, 0), 'ab', 'aB');
    await storage.writeLetterShapes(legacy.toJson());
    await storage.searchPages('example');
    await storage.close();
    final path = '${root.path}/notes.db';
    final db = sqlite3.open(path);
    try {
      db.execute('''CREATE TABLE case_words(
        digest TEXT PRIMARY KEY, pattern TEXT NOT NULL) WITHOUT ROWID''');
      db.execute('''CREATE TRIGGER interrupt BEFORE INSERT ON case_words
        BEGIN SELECT RAISE(ABORT,'simulated interruption'); END''');
    } finally {
      db.close();
    }
    await expectLater(storage.openCaseMemory(), throwsA(anything));
    expect(await storage.readLetterShapes(), legacy.toJson());
    await storage.close();
    final check = sqlite3.open(path);
    try {
      expect(check.select('SELECT * FROM case_profile'), isEmpty);
      check.execute('DROP TRIGGER interrupt');
    } finally {
      check.close();
    }
    final state = await storage.openCaseMemory();
    expect(state.shapes.keys, ['B']);
    expect(state.hasWords, isTrue);
    final key = LetterCaseProfile.wordKeys('ab').single;
    expect(await storage.casePatterns([key]), {key: '01'});
  });

  test('English and Auto keep a distinct lowercase y after learning happY', () async {
    final root = await Directory.systemTemp.createTemp('case-happy-');
    addTearDown(() => root.delete(recursive: true));
    final storage = StorageService(customRootDir: root);
    addTearDown(storage.close);
    final reader = _MobileOcr(storage);
    // A partial-stroke probe must not claim to recognize the full word.
    answer = (tag, verify, count) => tag == 'en' && count == 5 ? 'happy' : '';
    expect(await reader.learnCaseCorrection(word(0, 0, 5), 'happy', 'happY'), isTrue);
    final fresh = word(0, 0, 5);
    fresh.last = fresh.last.copyWith(points: const [
      StrokePoint(x: 108, y: 12), StrokePoint(x: 117, y: 31),
      StrokePoint(x: 127, y: 12), StrokePoint(x: 116, y: 48),
      StrokePoint(x: 109, y: 49),
    ]);
    for (final mode in ['en', 'auto']) {
      for (final on in [true, false]) {
        final read = await reader.recognizeHandwritingLines(
          strokes: fresh, languageCode: mode, protection: on,
        );
        expect(read.single.text, 'happy', reason: '$mode protection=$on');
      }
    }
    // If both halves report the full word, keep Auto's existing safety review.
    answer = (tag, verify, count) => tag == 'en' ? 'happy' : '';
    final ambiguous = await reader.recognizeHandwritingLines(
      strokes: fresh, languageCode: 'auto', protection: true,
    );
    expect(ambiguous.single.options, ['happy']);
  });

  test('shape tolerance transfers to a different word across modes', () async {
    final root = await Directory.systemTemp.createTemp('shape-transfer-');
    addTearDown(() => root.delete(recursive: true));
    final storage = StorageService(customRootDir: root);
    addTearDown(storage.close);
    final reader = _MobileOcr(storage);
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'vision#manageInkModels') return true;
      if (call.arguments['model'] != 'en') return [];
      return [{'text': 'cb', 'score': 0.0}];
    });
    expect(await reader.learnCaseCorrection(word(0, 0), 'ab', 'aB'), isTrue);
    for (final mode in ['en', 'auto']) {
      for (final on in [true, false]) {
        final outputs = <String>[];
        for (final dx in [0, 1, 2, 4, 6, 8]) {
          final ink = word(10, 20);
          ink[1] = ink[1].copyWith(points: [
            ink[1].points.first,
            StrokePoint(x: 47.0 + dx, y: 55),
            ink[1].points.last,
          ]);
          final lines = await reader.recognizeHandwritingLines(
            strokes: ink, languageCode: mode, protection: on,
          );
          outputs.add(lines.single.text);
        }
        expect(outputs, everyElement('cB'), reason: '$mode $on $outputs');
      }
    }
  });

  test('a joined neighbor does not block learning separate letters', () {
    final profile = LetterCaseProfile();
    final mixed = [...word(0, 0, 1), ...word(60, 0)];
    expect(profile.learn(mixed, 'one ab', 'one aB'), isTrue);
    final saved = profile.toJson();
    expect(saved.keys, unorderedEquals(['words', 'B']));
    final legacy = LetterCaseProfile()..load({'B': saved['B']});
    final result = CaseEvidence(legacy, 'cb', []).decide(word(10, 20));
    expect(result.text, 'cB');
    expect(legacy.toJson().keys, ['B']);
  });

  test('an unrelated shape does not inherit a case correction', () {
    final profile = LetterCaseProfile();
    expect(profile.learn(word(0, 0), 'ab', 'aB'), isTrue);
    final different = word(0, 0);
    different[1] = different[1].copyWith(points: [
      StrokePoint(x: 27, y: 0), StrokePoint(x: 27, y: 35),
    ]);
    final original = CaseEvidence(LetterCaseProfile(), 'cb', []).decide(different);
    final learned = CaseEvidence(profile, 'cb', []).decide(different);
    expect(learned.text, original.text);
    expect(learned.options, original.options);
  });

  test('joined words carry across modes, restarts, replacement and reset', () async {
    final root = await Directory.systemTemp.createTemp('joined-case-');
    addTearDown(() => root.delete(recursive: true));
    final storage = StorageService(customRootDir: root);
    addTearDown(storage.close);
    final strokes = word(0, 0, 3);
    final joined = [
      strokes.first.copyWith(points: strokes.expand((s) => s.points).toList()),
    ];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'vision#manageInkModels') return true;
      if (call.arguments['model'] != 'en') return [];
      return [{'text': 'phd', 'score': 0.0}];
    });
    final reader = _MobileOcr(storage);
    expect(await reader.learnCaseCorrection(joined, 'phd', 'PhD'), isTrue);
    final saved = await storage.casePatterns(LetterCaseProfile.wordKeys('phd').toList());
    expect(saved.values, ['101']);
    expect(saved.toString().toLowerCase(), isNot(contains('phd')));
    Future<RecognizedHandwritingLine> read(String mode, bool on) async {
      final restarted = _MobileOcr(storage);
      await restarted.prepareCaseProfile();
      return (await restarted.recognizeHandwritingLines(
          strokes: joined, languageCode: mode, protection: on,
        )).single;
    }
    for (final mode in ['en', 'auto']) {
      for (final on in [true, false]) {
        expect((await read(mode, on)).options, ['phd', 'PhD'], reason: '$mode $on');
      }
    }
    expect(await reader.learnCaseCorrection(joined, 'PhD', 'PHD'), isTrue);
    expect((await read('auto', false)).options, ['phd', 'PHD']);
    await reader.resetCaseProfile();
    expect((await read('en', false)).text, 'phd');
  });

  test('cursive case memory respects word boundaries and other scripts', () {
    final profile = LetterCaseProfile();
    final ink = word(0, 0, 1);
    expect(profile.learn(ink, 'phd notes', 'PhD notes'), isTrue);
    String read(String text) {
      final result = CaseEvidence(profile, text, []).decide(ink);
      return result.options.isEmpty ? result.text : result.options.last;
    }
    expect(read('စာ phd, notes!'), 'စာ PhD, notes!');
    expect(read('phds phd2 myphd'), 'phds phd2 myphd');
    expect(profile.learn(ink, 'phd', 'Pro'), isFalse);
    expect(read('phd'), 'PhD');
    final result = CaseEvidence(profile, 'phd', [
      {'phd': 0}, {'PhD': 0},
    ]).decide(ink);
    expect(result.text, 'PhD');
    expect(result.options, isEmpty);
  });

  test('case review and local corrections work across modes and restarts', () async {
    final root = await Directory.systemTemp.createTemp('letter-case-');
    addTearDown(() => root.delete(recursive: true));
    final storage = StorageService(customRootDir: root);
    addTearDown(storage.close);
    var reader = _MobileOcr(storage);
    var text = 'ab';
    var gap = .05;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'vision#manageInkModels') return true;
      if (call.arguments['model'] != 'en') return [];
      return [
        {'text': text, 'score': 0.0},
        {'text': '${text[0]}B', 'score': gap},
      ];
    });
    Future<RecognizedHandwritingLine> read(String mode, bool on) async =>
        (await reader.recognizeHandwritingLines(
          strokes: word(10, 20), languageCode: mode, protection: on,
        )).single;
    for (final mode in ['en', 'auto']) {
      for (final on in [true, false]) {
        final item = await read(mode, on);
        expect(item.options, containsAll(['ab', 'aB']), reason: '$mode $on');
        expect(item.text, isEmpty);
        expect(item.strokes, hasLength(2));
      }
    }
    gap = 100;
    expect((await read('auto', false)).text, 'ab');
    expect(await reader.learnCaseCorrection(word(0, 0), 'ab', 'ax'), isFalse);
    expect(await reader.learnCaseCorrection(word(0, 0), 'ab', 'aB'), isTrue);
    final state = await storage.openCaseMemory();
    expect(state.shapes.keys, ['B']);
    expect(state.hasWords, isTrue);
    await storage.close();
    reader = _MobileOcr(storage);
    await reader.prepareCaseProfile();
    text = 'cb';
    for (final mode in ['en', 'auto']) {
      for (final on in [true, false]) {
        expect((await read(mode, on)).text, 'cB');
      }
    }
    expect(await reader.learnCaseCorrection(word(0, 0), 'cB', 'cb'), isTrue);
    expect((await read('en', false)).text, 'cb');
    await reader.resetCaseProfile();
    final reset = await storage.openCaseMemory();
    expect(reset.shapes, isEmpty);
    expect(reset.hasWords, isFalse);
    gap = .05;
    expect((await read('en', true)).options, containsAll(['cb', 'cB']));
  });

  test('Auto checks a continuous stroke for a longer phrase', () async {
    var extra = true;
    var reading = 'discrete';
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'vision#manageInkModels') return true;
      if (call.arguments['model'] != 'en') return [];
      return [
        {'text': reading, 'score': 0.0},
        if (extra) {'text': 'discrete maths', 'score': 0.1},
      ];
    });
    Future<RecognizedHandwritingLine> read(double width) async {
      final joined = word(0, 0).first.copyWith(
        points: [
          for (var i = 0; i <= 16; i++)
            StrokePoint(x: i * width / 16, y: i.isEven ? 0 : 35),
        ],
      );
      final results = await ocr.recognizeHandwritingLines(
        strokes: [joined],
        languageCode: 'auto',
        protection: true,
      );
      expect(results.single.strokes, [joined]);
      return results.single;
    }

    final uncertain = await read(210);
    expect(uncertain.text, isEmpty);
    expect(uncertain.options, ['discrete maths', 'discrete']);
    extra = false;
    expect((await read(210)).text, 'discrete');
    reading = 'maths';
    expect((await read(210)).options, ['maths']);
  });

  for (final auto in [false, true]) {
    testWidgets('editor correction, undo and redo restore learning auto=$auto',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final storage = _EditorMemory();
      final source = word(60, 100, 3);
      final visible = word(65, 100, 3);
      final entry = InkConversion('cat', visible.map((s) => s.id).toSet(),
          source, visible.first.points.first, caseStyle: 'cleanCursive');
      final box = TextElement(id: 'box', x: 50, y: 90, text: 'cat', originalInk: source);
      final page = auto
          ? NotePage(id: 'p', textBoxes: [box])
          : NotePage(id: 'p', strokes: visible, conversions: [entry], ocrText: 'cat catalog');
      final book = Notebook(id: 'test', title: 'Test', createdAtMs: 1,
          updatedAtMs: 1, pages: [page]);
      await tester.pumpWidget(MaterialApp(home: EditorScreen(
        notebook: book, allNotebooks: [book], settings: AppSettings(),
        storage: storage, pdfService: PdfService(storage),
        ocrService: _MobileOcr(storage), onSettingsChanged: (_) {},
      )));
      await tester.pumpAndSettle();
      final layer = tester.widget<PageElementsLayer>(find.byType(PageElementsLayer).first);
      if (auto) {
        layer.onUpdateTextBox(box.copyWith(text: 'Cat'), recordUndo: true);
      } else {
        layer.onCorrectCase!(entry);
        await tester.pumpAndSettle();
        await tester.tap(find.text('c'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply'));
      }
      Future<void> verify(bool corrected) async {
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
        final expected = corrected ? 'Cat' : 'cat';
        expect(storage.saved.searchableText.trim(), auto ? expected : '$expected catalog');
        expect(storage.patterns.values.toList(), corrected ? ['100'] : <String>[]);
        expect(storage.shapes.containsKey('C'), corrected);
      }
      await verify(true);
      await tester.tap(find.byTooltip('Undo'));
      await verify(false);
      await tester.tap(find.byTooltip('Redo'));
      await verify(true);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  Future<void> checkEditor(
    WidgetTester tester, {
    required bool burmese,
    _DuringRecognition? interrupt,
  }) async {
    final first = burmese ? 'မြန်မာ' : 'discrete';
    final last = burmese ? 'စာအုပ်' : 'maths';
    final phrase = '$first $last';
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final storage = _AutoStorage();
    final book = Notebook(
      id: 'test',
      title: 'Auto',
      createdAtMs: 1,
      updatedAtMs: 1,
      pages: [NotePage(id: 'one')],
    );
    await tester.pumpWidget(MaterialApp(
      home: EditorScreen(
        notebook: book,
        allNotebooks: [book],
        settings: AppSettings(),
        storage: storage,
        pdfService: PdfService(storage),
        ocrService: ocr,
        onSettingsChanged: (_) {},
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Page, Handwriting & Export Options'));
    await tester.pumpAndSettle();
    for (final title in [
      'Live Handwriting Transform',
      burmese ? 'Burmese' : 'Auto (English + Burmese)',
      burmese ? 'Enable Burmese' : 'Enable Auto',
    ]) {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }
    var recognizeTail = false;
    answer = (tag, v, n) {
      if (tag != (burmese ? 'my' : 'en')) return '';
      final ratios = samples.map((s) =>
          (s['points'][1]['y'] - s['points'][0]['y']) /
          (s['points'][1]['x'] - s['points'][0]['x']));
      if (n == 7 || (n == 4 && ratios.every((h) => h > 3.3))) {
        return first;
      }
      return recognizeTail && n == 3 && ratios.every((h) => h < 3.3)
          ? last : '';
    };
    Future<void> write(double y) async {
      for (var i = 0; i < 7; i++) {
        final x = 450.0 + 27 * i + (i >= 4 ? 6 : 0);
        final pen = await tester.startGesture(Offset(x, y),
            kind: PointerDeviceKind.stylus);
        await pen.moveTo(Offset(x + 10, y + (i < 4 ? 39 : 29)));
        await pen.moveTo(Offset(x + 22, y + 2));
        await pen.up();
      }
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 500));
    }
    if (interrupt != null) {
      recognizeTail = true;
      final gate = recognitionGate = Completer<void>();
      await write(300);
      expect(calls, isNotEmpty);
      expect(storage.saved.strokes, hasLength(7));
      Future<void> tap(String text) async {
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      switch (interrupt) {
        case _DuringRecognition.off:
          await tap('Off');
          expect(find.text('Change'), findsNothing);
        case _DuringRecognition.language:
        case _DuringRecognition.switchBack:
          if (interrupt == _DuringRecognition.switchBack) {
            // Queue another batch behind the outstanding platform request.
            await write(440);
          }
          await tap('Change');
          await tap('Burmese');
          await tap('Enable Burmese');
          expect(find.textContaining('Live Transform: Burmese'), findsOneWidget);
          if (interrupt == _DuringRecognition.switchBack) {
            await tap('Change');
            await tap('Auto (English + Burmese)');
            await tap('Enable Auto');
          }
        case _DuringRecognition.protection:
          await tap('Change');
          await tap('Smart Ink Protection');
          await tap('Enable Auto');
          expect(find.textContaining('Protection off'), findsOneWidget);
        case _DuringRecognition.undo:
        case _DuringRecognition.undoRedo:
          await tester.tap(find.byTooltip('Undo'));
          await tester.pumpAndSettle();
          if (interrupt == _DuringRecognition.undoRedo) {
            await tester.tap(find.byTooltip('Redo'));
            await tester.pumpAndSettle();
          }
      }
      gate.complete();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 800));
      final count = switch (interrupt) {
        _DuringRecognition.undo => 6,
        _DuringRecognition.switchBack => 14,
        _ => 7,
      };
      expect(storage.saved.strokes, hasLength(count));
      expect(storage.saved.textBoxes, isEmpty);
      expect(find.textContaining('Review ('), findsNothing);
      if (interrupt == _DuringRecognition.undo) {
        await tester.tap(find.byTooltip('Redo'));
        await tester.pump(const Duration(milliseconds: 800));
        expect(storage.saved.strokes, hasLength(7));
      }
      if (interrupt == _DuringRecognition.switchBack) {
        await write(570);
        expect(storage.saved.textBoxes.single.text, phrase);
        expect(storage.saved.strokes, hasLength(14));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      return;
    }
    await write(300);
    expect(storage.saved.strokes, hasLength(7));
    expect(storage.saved.textBoxes, isEmpty);
    await tester.tap(find.text('Review (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep ink'));
    await tester.pumpAndSettle();
    recognizeTail = true;
    await write(440);
    expect(find.text(phrase), findsOneWidget);
    expect(storage.saved.strokes, hasLength(7));
    final box = storage.saved.textBoxes.single;
    expect(box.text, phrase);
    if (burmese) expect(box.fontFamily, 'NotoMyanmar');
    expect(box.originalInk, hasLength(7));
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(storage.saved.strokes, hasLength(14));
    expect(storage.saved.textBoxes, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  }

  for (final action in _DuringRecognition.values) {
    testWidgets('Delayed Auto result is ignored after ${action.name}',
        (tester) => checkEditor(tester, burmese: false, interrupt: action));
  }

  testWidgets('Auto preserves the full phrase through review, undo and save',
      (tester) => checkEditor(tester, burmese: false));
  testWidgets('Burmese preserves the full phrase through review, undo and save',
      (tester) => checkEditor(tester, burmese: true));

  for (final protect in [true, false]) {
    test('Burmese checks joined and spaced candidates protection=$protect', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'vision#manageInkModels') return true;
        if (call.arguments['model'] != 'my') return [];
        return [
          for (final text in ['မြန်မာ', 'မြန်မာစာအုပ်', 'မြန်မာ စာအုပ်'])
            {'text': text, 'score': 0.0},
        ];
      });
      final ink = word(0, 0).first.copyWith(
        points: [
          for (var i = 0; i <= 16; i++)
            StrokePoint(x: 10.0 * i, y: i.isEven ? 0 : 35),
        ],
      );
      final line = (await ocr.recognizeHandwritingLines(
        strokes: [ink],
        languageCode: 'my',
        protection: protect,
      )).single;
      expect(line.text, isEmpty);
      expect(line.options, containsAll(['မြန်မာစာအုပ်', 'မြန်မာ စာအုပ်']));
      expect(line.strokes, [ink]);
    });

    test('Burmese never claims an unreadable separate word protection=$protect', () async {
      final first = word(0, 0);
      final last = word(120, 0, 3);
      answer = (tag, v, n) => tag == 'my' && n == 2 ? 'စာအုပ်' : '';
      final lines = await ocr.recognizeHandwritingLines(
        strokes: [...first, ...last],
        languageCode: 'my',
        protection: protect,
      );
      expect(lines.single.text, 'စာအုပ်');
      expect(lines.single.strokes, first);
    });

    for (final gap in [0.0, 11.0, 35.0]) {
      test('Burmese keeps both words gap=$gap protection=$protect', () async {
        final left = word(0, 0, 4);
        final right = word(left.last.points.last.x + gap, 0, 3)
            .map((s) => s.scaleAround(Offset.zero, 1, .9))
            .toList();
        if (!protect) missing.add('en');
        answer = (tag, v, n) {
          if (tag != 'my') return '';
          final heights = samples.map((s) =>
              s['points'][1]['y'] - s['points'][0]['y']);
          if (n == 7 || (n == 4 && heights.every((h) => h == 35))) {
            return 'မြန်မာ';
          }
          return n == 3 && heights.every((h) => h < 35) ? 'စာအုပ်' : '';
        };
        final lines = await ocr.recognizeHandwritingLines(
          strokes: [...left, ...right],
          languageCode: 'my',
          protection: protect,
        );
        final merged = OcrService.mergeLineSegments(lines, spaceScriptTransitions: false);
        expect(merged.single.text, 'မြန်မာ စာအုပ်');
        expect(merged.single.strokes, [...left, ...right]);
        expect(models, protect ? {'en', 'my'} : {'my'});
      });
    }

    test('Burmese keeps uncertainty and late marks protection=$protect', () async {
      final mark = word(0, 0).first.copyWith(
        id: 'late',
        points: const [StrokePoint(x: 12, y: 1), StrokePoint(x: 16, y: 3)],
      );
      final ink = [...word(0, 0, 4), ...word(114, 0, 3), mark];
      answer = (tag, v, n) =>
          tag == 'my' && (n == 8 || n == 5) ? 'မြန်မာ' : '';
      final lines = await ocr.recognizeHandwritingLines(
        strokes: ink,
        languageCode: 'my',
        protection: protect,
      );
      expect(lines.single.text, isEmpty);
      expect(lines.single.options, contains('မြန်မာ'));
      expect(lines.single.strokes, ink);
    });
  }

  for (final protect in [true, false]) {
    for (final gap in [0.0, 11.0, 35.0]) {
      test('Auto keeps both English words gap=$gap protection=$protect', () async {
        final left = word(0, 0, 4);
        final right = word(left.last.points.last.x + gap, 0, 3)
            .map((s) => s.scaleAround(Offset.zero, 1, .9))
            .toList();
        // The joined input loses its last word even when both passes agree.
        answer = (tag, v, n) {
          if (tag != 'en') return '';
          final heights = samples.map((s) =>
              s['points'][1]['y'] - s['points'][0]['y']);
          if (n == 7 || (n == 4 && heights.every((h) => h == 35))) {
            return 'discrete';
          }
          return n == 3 && heights.every((h) => h < 35) ? 'maths' : '';
        };
        final lines = await ocr.recognizeHandwritingLines(
          strokes: [...left, ...right],
          languageCode: 'auto',
          protection: protect,
        );
        final merged = OcrService.mergeLineSegments(lines);
        expect(merged.single.text, 'discrete maths');
        expect(merged.single.strokes, [...left, ...right]);
      });
    }

    test('Auto leaves incomplete English input for review protection=$protect', () async {
      final ink = [...word(0, 0, 4), ...word(114, 0, 3)];
      answer = (tag, v, n) =>
          tag == 'en' && (n == 7 || n == 4) ? 'discrete' : '';
      final result = await ocr.recognizeHandwritingLines(
        strokes: ink,
        languageCode: 'auto',
        protection: protect,
      );
      expect(result.single.text, isEmpty);
      expect(result.single.options, contains('discrete'));
      expect(result.single.strokes, ink);
    });
  }

  test('Burmese retains numeric labels without protection', () async {
    answer = (tag, v, n) => '123';
    final lines = await ocr.recognizeHandwritingLines(
      strokes: word(0, 0),
      languageCode: 'my',
    );
    expect(lines.single.text, '123');
    expect(models, {'my'});
  });

  for (final tag in ['en', 'my']) {
    for (final protect in [true, false]) {
      for (final overlap in [1.5, 1.1, 1.0, 0.9, 0.8, 0.7, 0.6]) {
        test('single $tag protection=$protect overlap=$overlap', () async {
          final english = tag == 'en';
          if (!protect) missing.add(english ? 'my' : 'en');
          final line = english
              ? recording(1.54).take(4).toList()
              : recording(1.54).skip(4).toList();
          final phrase = english ? 'I am' : 'မောင်မောင်';
          final height = english ? 128 : 168;
          final next = [
            for (final stroke in line)
              stroke
                  .translate(0, height * 1.54 * overlap)
                  .copyWith(id: 'next-${stroke.id}'),
          ];
          answer = (model, v, n) => model == tag ? phrase : '';
          final result = await ocr.recognizeHandwritingLines(
            strokes: [...line, ...next],
            languageCode: tag,
            protection: protect,
          );
          expect(models, protect ? {'en', 'my'} : {tag});
          expect(
            result.map((l) => l.strokes.map((s) => s.id).toList()).toList(),
            [line.map((s) => s.id).toList(), next.map((s) => s.id).toList()],
          );
          expect(result.map((l) => l.text), [phrase, phrase]);
          expect(
            calls.where((t) => t == tag).length,
            greaterThanOrEqualTo(protect ? 4 : 2),
          );
        });
      }
    }
  }

  for (final mode in ['en', 'my', 'auto']) {
    Future<List<RecognizedHandwritingLine>> recognize(
      List<InkStroke> strokes,
    ) => ocr.recognizeHandwritingLines(
      strokes: strokes,
      languageCode: mode,
      protection: true,
    );
    for (final tag in ['en', 'my']) {
      if (mode != 'auto' && tag != mode) continue;
      test(
        '$mode protected individual $tag letters have no word length requirement',
        () async {
          final alphabet = tag == 'en'
              ? 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
              : 'ကခဂဃငစဆဇဈညဋဌဍဎဏတထဒဓနပဖဗဘမယရလဝသဟဠအဉဥဦဧဩဪ';
          for (final char in alphabet.split('')) {
            answer = (model, v, n) => model == tag ? char : '';
            final result = await recognize(word(10, 20, 1));
            expect(result.single.text, char, reason: char);
            expect(result.single.options, isEmpty);
          }
          expect(models, {'en', 'my'});
        },
      );
    }
    test(
      '$mode preserves mismatched single letter readings for review',
      () async {
        final chosen = mode == 'my' ? 'my' : 'en';
        final pair = mode == 'my' ? ['မ', 'က'] : ['R', 'P'];
        answer = (model, v, n) => model == chosen ? pair[v ? 1 : 0] : '';
        final result = await recognize(word(0, 0, 1));
        expect(result.single.text, isEmpty);
        expect(result.single.options, pair);
      },
    );
    test('$mode rejects isolated marks, digits and formula results', () async {
      for (final invalid in ['ိ', '္', '၀', '0', '+', '-', '?', 'x=2', 'ไทย']) {
        answer = (model, v, n) => invalid;
        expect(await recognize(word(0, 0, 1)), isEmpty, reason: invalid);
      }
    });
    test('$mode protects closed circles via review', () async {
      final circle = word(0, 0).first.copyWith(
        points: [
          for (int i = 0; i <= 32; i++)
            StrokePoint(
              x: 50 + 30 * math.cos(i * math.pi / 16),
              y: 50 + 30 * math.sin(i * math.pi / 16),
            ),
        ],
      );
      answer = (model, v, n) => model == 'en' ? 'O' : 'ဝ';
      final result = await recognize([circle]);
      expect(result.single.text, isEmpty);
      expect(
        result.single.options,
        mode == 'en'
            ? ['O']
            : mode == 'my'
            ? ['ဝ']
            : ['O', 'ဝ'],
      );
    });
  }
  test(
    'Auto reviews tied letters and converts separated scripts independently',
    () async {
      answer = (tag, v, n) => tag == 'en' ? 'A' : 'က';
      final tied = await ocr.recognizeHandwritingLines(
        strokes: word(0, 0, 1),
        languageCode: 'auto',
        protection: true,
      );
      expect(tied.single.text, isEmpty);
      expect(tied.single.options, ['A', 'က']);
      answer = (tag, v, n) =>
          tag == 'en' ? (n == 1 ? 'A' : '') : (n == 2 ? 'က' : '');
      final separate = await ocr.recognizeHandwritingLines(
        strokes: [...word(0, 0, 1), ...word(100, 0, 2)],
        languageCode: 'auto',
        protection: true,
      );
      expect(separate.map((l) => l.text), ['A', 'က']);
    },
  );
  test(
    'English accepts printed H, dotted i and reviews a vertical stroke',
    () async {
      InkStroke line(String id, double a, double b, double c, double d) =>
          word(0, 0).first.copyWith(
            id: id,
            points: [
              StrokePoint(x: a, y: b),
              StrokePoint(x: c, y: d),
            ],
          );
      final stem = line('s', 0, 0, 0, 40);
      answer = (tag, v, n) => n == 3
          ? 'H'
          : n == 2
          ? 'i'
          : 'I';
      Future<RecognizedHandwritingLine> read(List<InkStroke> strokes) async =>
          (await ocr.recognizeHandwritingLines(
            strokes: strokes,
            protection: true,
          )).single;
      expect(
        (await read([
          stem,
          line('r', 26, 0, 26, 40),
          line('bar', 0, 20, 26, 20),
        ])).text,
        'H',
      );
      expect((await read([stem, line('dot', 0, -10, 1, -9)])).text, 'i');
      expect((await read([stem])).options, ['I']);
    },
  );
  for (final style in HandwritingFormatStyle.values.where(
    (style) => style.languageCode == 'en',
  )) {
    test(
      'sampled letters in ${style.name} reach conversion or Review',
      () async {
        final missed = <String>[];
        for (final letter
            in 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'.split(
              '',
            )) {
          var id = 0;
          final ink = HandwritingBeautifier.synthesizeText(
            text: letter,
            targetBounds: const Rect.fromLTWH(60, 100, 50, 55),
            style: style,
            colorValue: 0xff000000,
            baseWidth: 3,
            maxPageWidth: 794,
            nextId: () => (id++).toString(),
          );
          final expected = style == HandwritingFormatStyle.architecturalCaps
              ? letter.toUpperCase()
              : letter;
          answer = (tag, v, n) => expected;
          final result = await ocr.recognizeHandwritingLines(
            strokes: ink,
            protection: true,
          );
          if (result.length != 1 ||
              result.single.strokes.length != ink.length ||
              (result.single.text != expected &&
                  !result.single.options.contains(expected))) {
            missed.add(letter);
          }
        }
        expect(missed, isEmpty);
      },
    );
  }
  for (final mode in ['en', 'my', 'auto']) {
    for (final on in [true, false]) {
      if (!on && mode != 'auto') continue;
      for (final gap in [30, 0, -2]) {
        for (final reverse in [true, false]) {
          test('mixed $mode smart=$on gap=$gap reverse=$reverse', () async {
            // Distinct pen paths. Fragments with the same number of
            // strokes as a real word must not receive its mock reading.
            List<InkStroke> sample(double x, bool my) => word(x, 20, my ? 3 : 2)
                .map(
                  (s) => my
                      ? s.copyWith(
                          points: [
                            s.points.first,
                            s.points[1].translate(0, -8),
                            s.points.last,
                          ],
                        )
                      : s,
                )
                .toList();
            final first = sample(0, reverse);
            final second = sample(first.last.points.last.x + gap, !reverse);
            answer = (tag, v, n) {
              final heights = samples
                  .map((s) => s['points'][1]['y'] - s['points'][0]['y'])
                  .toSet();
              if (heights.length != 1) return '';
              if (tag == 'en' && n == 2 && heights.single == 35) return 'Hello';
              if (tag == 'my' && n == 3 && heights.single == 27) {
                return 'မြန်မာ';
              }
              return '';
            };
            final lines = await ocr.recognizeHandwritingLines(
              strokes: [...first, ...second],
              languageCode: mode,
              protection: on,
            );
            final expected = [first, second]
                .where(
                  (part) =>
                      mode == 'auto' || (mode == 'en') == (part.length == 2),
                )
                .toList();
            expect(lines.map((l) => l.strokes), expected);
            expect(
              lines.map((l) => l.text),
              expected.map((p) => p.length == 2 ? 'Hello' : 'မြန်မာ'),
            );
            expect(models, {'en', 'my'});
          });
        }
      }
    }
    if (mode != 'auto') {
      test(
        '$mode protection preserves competing script even with selected-model guesses',
        () async {
          answer = (tag, v, n) => tag == 'en'
              ? (mode == 'en' ? 'X' : 'Hello')
              : (mode == 'my' ? 'က' : 'မြန်မာ');
          expect(
            await ocr.recognizeHandwritingLines(
              strokes: word(0, 0),
              languageCode: mode,
              protection: true,
            ),
            isEmpty,
          );
          missing.add(mode == 'en' ? 'my' : 'en');
          calls.clear();
          expect(
            await ocr.recognizeHandwritingLines(
              strokes: word(0, 0),
              languageCode: mode,
              protection: true,
            ),
            isEmpty,
          );
          expect(calls, isEmpty);
        },
      );
    }
  }
  for (final on in [true, false]) {
    test('joined mixed single reading $on', () async {
      answer = (tag, v, n) => tag == 'en' ? 'Helloမြန်မာစာ' : '';
      final result = await ocr.recognizeHandwritingLines(
        strokes: word(0, 0, 1),
        languageCode: 'auto',
        protection: on,
      );
      expect(result.single.text, 'Helloမြန်မာစာ');
    });
  }
  // Adjacent scripts touch even though the strokes within each script
  // have small spaces. Repeated letters must not determine the split.
  for (final protect in [true, false]) {
    for (final mode in ['en', 'my', 'auto']) {
      if (!protect && mode != 'auto') continue;
      for (final scripts in ['en my', 'my en', 'en my en', 'my en my en']) {
        test('long unspaced $scripts in $mode protected=$protect', () async {
          final parts = <List<InkStroke>>[];
          var x = 0.0;
          for (final tag in scripts.split(' ')) {
            final part = word(x, 10, 5)
                .map(
                  (s) => tag == 'my'
                      ? s.copyWith(
                          points: [
                            s.points.first,
                            s.points[1].translate(0, -8),
                            s.points.last,
                          ],
                        )
                      : s,
                )
                .toList();
            parts.add(part);
            x = part.last.points.last.x;
          }
          answer = (tag, v, n) {
            if (n != 5) return '';
            final heights = samples
                .map((s) => s['points'][1]['y'] - s['points'][0]['y'])
                .toSet();
            if (heights.length != 1) return '';
            if (tag == 'my' && heights.single == 27) return 'မြန်မာ';
            if (tag == 'en' && heights.single == 35) return 'Hello';
            return '';
          };
          final lines = await ocr.recognizeHandwritingLines(
            strokes: parts.expand((s) => s).toList(),
            languageCode: mode,
            protection: protect,
          );
          final expected = parts
              .where(
                (strokes) =>
                    mode == 'auto' ||
                    (mode == 'en') == (strokes.first.points[1].y == 45),
              )
              .toList();
          expect(lines.map((l) => l.strokes), expected);
          expect(
            lines.map((l) => l.text),
            expected.map(
              (part) => part.first.points[1].y == 45 ? 'Hello' : 'မြန်မာ',
            ),
          );
        });
      }
    }
  }
  for (final zoom in [0.5, 1.0, 1.54, 3.0]) {
    for (final protect in [true, false]) {
      test(
        'recorded overlapping English and Myanmar rows $zoom protection=$protect',
        () async {
          final ink = recording(zoom);
          answer = (tag, v, n) => switch (n) {
            4 => tag == 'en' ? 'I am' : 'က',
            6 => tag == 'my' ? 'မောင်မောင်' : 'X',
            _ => '',
          };
          final result = await ocr.recognizeHandwritingLines(
            strokes: ink,
            languageCode: 'auto',
            protection: protect,
          );
          expect(result.map((l) => l.strokes), [
            ink.take(4).toList(),
            ink.skip(4).toList(),
          ]);
          expect(result.map((l) => l.text), ['I am', 'မောင်မောင်']);
        },
      );
    }
  }

  test(
    'Auto offers unstable row readings without replacing that ink',
    () async {
      answer = (tag, v, n) => n == 4
          ? (tag == 'en' ? (v ? 'I can' : 'I am') : 'က')
          : (tag == 'my' ? 'မောင်မောင်' : 'X');
      final result = await ocr.recognizeHandwritingLines(
        strokes: recording(1),
        languageCode: 'auto',
        protection: true,
      );
      expect(result.first.options, ['I am', 'I can']);
      expect(result.first.text, isEmpty);
      expect(result.last.text, 'မောင်မောင်');
    },
  );
  test(
    'Auto preserves phrase spaces and ignores late small marks as row breaks',
    () async {
      final ink = recording(1).take(4).toList();
      final mark = ink.first.copyWith(
        id: 'mark',
        points: const [StrokePoint(x: 96, y: 195), StrokePoint(x: 99, y: 203)],
      );
      answer = (tag, v, n) => tag == 'en' ? (v ? 'I am' : 'Iam') : 'က';
      final result = await ocr.recognizeHandwritingLines(
        strokes: [...ink, mark],
        languageCode: 'auto',
        protection: true,
      );
      expect(result.single.strokes, [...ink, mark]);
      expect(result.single.text, 'I am');
    },
  );
  test(
    'Auto never collapses a whole row to one letter, formula or foreign script',
    () async {
      for (final invalid in ['I', 'a', 'x=3', '日本語']) {
        answer = (tag, v, n) => tag == 'en' ? invalid : 'က';
        final result = await ocr.recognizeHandwritingLines(
          strokes: recording(1),
          languageCode: 'auto',
          protection: true,
        );
        expect(result, isEmpty);
      }
    },
  );
  for (final mode in ['en', 'my', 'auto']) {
    for (final on in [true, false]) {
      final name = '$mode protection=$on';
      Future<List<RecognizedHandwritingLine>> run([List<InkStroke>? strokes]) =>
          ocr.recognizeHandwritingLines(
            strokes: strokes ?? word(0, 0),
            languageCode: mode,
            protection: on,
          );
      if (mode != 'my') {
        test('$name restores mixed case from written letter shapes', () async {
          for (final (written, prediction) in [
            ('MeT', 'Met'),
            ('Met', 'MeT'),
            ('phD', 'Phd'),
            ('gPt', 'gpt'),
          ]) {
            // Independent pen paths with a baseline at 40 and x-height 21.
            const paths = {
              'M': [[0,40, 1,0, 10,22, 20,0, 21,40]],
              'e': [[1,30, 17,29, 14,21, 7,19, 1,26, 1,35, 7,40, 17,38]],
              'T': [[0,1, 21,0], [11,1, 10,40]],
              't': [[8,5, 8,38, 15,40], [1,18, 17,18]],
              'p': [[1,18, 1,53], [1,20, 12,18, 18,27, 13,37, 1,37]],
              'h': [[1,0, 1,40, 2,24, 10,19, 17,24, 17,40]],
              'D': [[1,0, 1,40], [1,0, 15,4, 21,20, 14,36, 1,40]],
              'g': [[18,19, 6,19, 1,29, 6,38, 18,34, 18,19, 18,49, 8,54, 1,50]],
              'P': [[1,0, 1,40], [1,0, 16,2, 20,11, 16,20, 1,20]],
            };
            final ink = <InkStroke>[];
            for (var i = 0; i < written.length; i++) {
              for (final path in paths[written[i]]!) {
                ink.add(word(0, 0).first.copyWith(
                  id: 'case-${ink.length}',
                  points: [
                    for (var j = 0; j < path.length; j += 2)
                      StrokePoint(x: 25.0 * i + path[j], y: 100.0 + path[j + 1]),
                  ],
                ));
              }
            }
            answer = (tag, v, n) => tag == 'en' && n == ink.length ? prediction : '';
            final result = await run(ink);
            expect(result.map((line) => line.text), [written], reason: written);
            if (written == 'MeT') {
              final joined = [
                ink.first.copyWith(points: [...ink[0].points, ...ink[1].points]),
                ...ink.skip(2),
              ];
              answer = (tag, v, n) => tag == 'en' && n == joined.length ? 'Met' : '';
              expect((await run(joined)).single.text, 'MeT');
            }
          }
        });
        test('$name treats all English words alike across model conflicts', () async {
          for (final value in [
            'phd', 'phD', 'pHd', 'pHD', 'Phd', 'PhD', 'PHd', 'PHD',
            'aaa', 'bbb', 'Notes', 'ccc', 'zZz', 'RhYthMs', 'qW', 'BcdFghJklMnpQrstVwXyZ',
          ]) {
            answer = (tag, v, n) => tag == 'en' ? value : 'စာ';
            final item = (await run()).single;
            final review = on || mode == 'auto';
            expect(item.text, review ? '' : value, reason: value);
            expect(item.options, [
              if (review) value,
              if (mode == 'auto') 'စာ',
            ], reason: value);
          }
          answer = (tag, v, n) => tag == 'en' ? (v ? 'P H D' : 'phD') : '';
          expect((await run()).single.text, 'phD');
        });
        test('$name accepts English without vowels and preserves case', () async {
          for (final value in ['phd', 'PhD', 'PHD', 'Crwth', 'brr', 'tSk', 'my PhD']) {
            answer = (tag, v, n) => tag == 'en' ? value : '';
            final result = (await run()).single;
            expect(result.text, value, reason: value);
            expect(result.options, isEmpty, reason: value);
          }
        });
      }
      test('$name installed models and ambiguous readings', () async {
        final item = (await run()).single;
        expect(models, on || mode == 'auto' ? {'en', 'my'} : {mode});
        expect(calls.length, (on ? 2 : 1) * models.length);
        if (mode == 'auto') {
          expect(item.options, ['Notes', 'စာ']);
          expect(item.text, isEmpty);
        } else if (on) {
          expect(item.text, isEmpty);
          expect(item.options, [mode == 'en' ? 'Notes' : 'စာ']);
        } else {
          expect(item.text, mode == 'my' ? 'စာ' : 'Notes');
        }
      });
      test('$name short words with only required models installed', () async {
        if (!on && mode != 'auto') missing.add(mode == 'my' ? 'en' : 'my');
        answer = (tag, v, n) => tag == 'en'
            ? (mode == 'my' ? '' : 'go')
            : mode == 'my'
            ? 'စာ'
            : 'က';
        expect((await run()).single.text, mode == 'my' ? 'စာ' : 'go');
        expect(models.intersection(missing), isEmpty);
      });
      test('$name unstable recognition', () async {
        answer = (tag, v, n) =>
            tag == 'en' ? (v ? 'Dog' : 'Cat') : (v ? 'မေ' : 'စာ');
        expect(await run(), on ? isEmpty : isNotEmpty);
      });
      test('$name formula and digits', () async {
        for (final value in ['123', '4+5', 'x=3']) {
          answer = (tag, v, n) => tag == 'en' ? value : '၁၂၃';
          expect(await run(), on ? isEmpty : isNotEmpty);
        }
      });
      test('$name drawn equals sign', () async {
        final bar = word(0, 0).first.copyWith(
          points: [StrokePoint(x: 0, y: 20), StrokePoint(x: 30, y: 20)],
        );
        final result = await run([
          bar,
          bar.translate(0, 10).copyWith(id: 'bar2'),
        ]);
        expect(result, on ? isEmpty : isNotEmpty);
        expect(calls.isEmpty, on);
      });
      test('$name multiple lines and original stroke identities', () async {
        final first = word(2, 3), second = word(3, 120, 3);
        answer = (tag, v, n) => mode != 'auto' && tag != mode
            ? ''
            : tag == 'my'
            ? (mode == 'auto' && n == 2 ? 'က' : 'မေ')
            : (mode == 'auto' && n == 3 ? 'X' : 'Hi');
        final result = await run([...second, ...first]);
        expect(result.map((x) => x.strokes), [first, second]);
        expect(result.map((x) => x.text), [
          mode == 'my' ? 'မေ' : 'Hi',
          mode == 'en' ? 'Hi' : 'မေ',
        ]);
      });
      test('$name empty and excluded ink', () async {
        expect(await run([]), isEmpty);
        for (final tool in [PenToolType.laser, PenToolType.highlighter]) {
          expect(await run([word(0, 0).first.copyWith(tool: tool)]), isEmpty);
        }
        expect(calls, isEmpty);
      });
      if (on || mode != 'en') {
        test('$name missing required model', () async {
          missing.add(mode == 'en' ? 'en' : 'my');
          expect(await run(), isEmpty);
          expect(calls, isEmpty);
        });
      }
      if (mode == 'auto') {
        test('$name mixed line in spatial order with separate words', () async {
          answer = (tag, v, n) => tag == 'en'
              ? (n == 2 ? 'Notes' : 'X')
              : (n == 2 ? 'က' : 'စာအုပ်');
          final result = await run([...word(140, 0, 3), ...word(0, 0)]);
          expect(result.map((x) => x.text), ['Notes', 'စာအုပ်']);
        });
        test('$name failed recognizer never picks its competitor', () async {
          answer = (tag, v, n) {
            if (tag == 'my') throw PlatformException(code: 'model_failure');
            return 'Notes';
          };
          await expectLater(run(), throwsA(isA<PlatformException>()));
        });
      }
      if (on) {
        test('$name third script keeps ink', () async {
          answer = (tag, v, n) => '日本語';
          expect(await run(), isEmpty);
        });
        test('$name stable short word despite punctuation and case', () async {
          answer = (tag, v, n) => mode != 'auto' && tag != mode
              ? ''
              : tag == 'en'
              ? (v ? 'go' : 'Go!')
              : (mode == 'my' ? (v ? 'စာ' : 'စာ။') : 'က');
          expect((await run()).single.text, mode == 'my' ? 'စာ။' : 'Go!');
        });
      }
    }
  }
  for (final stable in ['en', 'my']) {
    test('Auto resolves initial ambiguity with stable $stable', () async {
      answer = (tag, v, n) => tag == 'en'
          ? (stable != tag && v ? 'Cat' : 'Notes')
          : (stable != tag && v ? 'မေ' : 'စာ');
      final result = await ocr.recognizeHandwritingLines(
        strokes: word(0, 0),
        languageCode: 'auto',
        protection: true,
      );
      expect(result.single.text, stable == 'en' ? 'Notes' : 'စာ');
    });
  }

  test('dual-pass top-N consensus recovers agreed word and normalizes timestamps/duplicates', () async {
    final capturedT = <int>[];
    final capturedPtsCounts = <int>[];
    final preContexts = <String, List<String?>>{'en': [], 'my': []};
    messenger.setMockMethodCallHandler(channel, (call) async {
      final a = call.arguments as Map;
      final tag = a['model'] as String;
      if (call.method == 'vision#manageInkModels') return true;
      final ctx = a['context'] as Map?;
      final verify = ctx == null;
      if (!verify) {
        preContexts[tag]!.add(ctx['preContext'] as String?);
      }
      final st = a['ink']['strokes'] as List;
      final firstPts = st.first['points'] as List;
      capturedPtsCounts.add(firstPts.length);
      capturedT.add(firstPts.first['t'] as int);
      if (tag == 'my') return [{'text': '', 'score': 0.0}];
      if (st.length == 2) {
        // Word 1: pass 1 top-1 = 'teh', pass 2 top-1 = 'the', both agree on 'the'
        return verify
            ? [{'text': 'the', 'score': 0.1}, {'text': 'thy', 'score': 0.5}]
            : [{'text': 'teh', 'score': 0.2}, {'text': 'the', 'score': 0.3}];
      }
      // Word 2: exact match
      return [{'text': 'notes', 'score': 0.1}];
    });

    final now = 1766200000000;
    final w1 = [
      InkStroke(
        id: 'w1a',
        tool: PenToolType.fountain,
        colorValue: 0xff000000,
        width: 3,
        points: [
          StrokePoint(x: 0, y: 0, timestampMs: now),
          StrokePoint(x: 10, y: 35, timestampMs: now + 20),
          StrokePoint(x: 10, y: 35, timestampMs: now + 30), // exact duplicate
          StrokePoint(x: 10, y: 35, timestampMs: now + 40), // exact duplicate
          StrokePoint(x: 22, y: 2, timestampMs: now + 60),
        ],
      ),
      InkStroke(
        id: 'w1b',
        tool: PenToolType.fountain,
        colorValue: 0xff000000,
        width: 3,
        points: [
          StrokePoint(x: 27, y: 0, timestampMs: now + 180),
          StrokePoint(x: 37, y: 35, timestampMs: now + 200),
          StrokePoint(x: 49, y: 2, timestampMs: now + 220),
        ],
      ),
    ];
    final w2 = word(120, 0, 3);
    final result = await ocr.recognizeHandwritingLines(
      strokes: [...w1, ...w2],
      languageCode: 'en',
      protection: true,
    );
    expect(result.map((l) => l.text), ['the', 'notes']);
    // Timestamps normalized to start at 0 (relative, not 13-digit epoch ms)
    expect(capturedT.first, 0);
    // Exact duplicate hold points dropped while endpoints kept (5 -> 3)
    expect(capturedPtsCounts.first, 3);
    // Same-script preContext passed to word 2 (and NOT leaked to Burmese)
    expect(preContexts['en']!.first, isNull);
    expect(preContexts['en']!.skip(1), everyElement('the'));
    expect(preContexts['my'], everyElement(isNull));
  });

  test('local math isolation protects equation while converting far prose on same line', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      final a = call.arguments as Map;
      final tag = a['model'] as String;
      if (call.method == 'vision#manageInkModels') return true;
      final st = a['ink']['strokes'] as List;
      if (tag == 'my') return [{'text': '', 'score': 0.0}];
      return [{'text': st.length == 2 ? 'Note:' : 'x=2', 'score': 0.1}];
    });
    final prose = word(0, 0, 2); // right = 49, height = 35
    final mathWord = word(140, 0, 3); // gap = 91 > 35 * 1.2 (42)
    final result = await ocr.recognizeHandwritingLines(
      strokes: [...prose, ...mathWord],
      languageCode: 'en',
      protection: true,
    );
    expect(result.map((l) => l.text), ['Note:']);
    expect(result.single.strokes.map((s) => s.id), prose.map((s) => s.id));
  });
}
