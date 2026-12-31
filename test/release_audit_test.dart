import 'dart:io';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/app_settings.dart';
import 'package:my_notes/models/note_page.dart';
import 'package:my_notes/models/study_models.dart';
import 'package:my_notes/services/ai_study_service.dart';
import 'package:my_notes/services/storage_service.dart';
import 'package:my_notes/services/audio_service.dart';
import 'package:my_notes/widgets/editor/audio_recorder_bar.dart';
import 'package:my_notes/utils/page_export_renderer.dart';

class _Audio extends AudioService {
  int stopped = 0;
  @override
  Future<bool> startRecording(String outputPath) async {
    await File(outputPath).writeAsBytes([1, 2, 3]);
    return true;
  }

  @override
  Future<String?> stopRecording() async {
    stopped++;
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late StorageService storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('notes_release_');
    storage = StorageService(customRootDir: dir);
  });
  tearDown(() async {
    await storage.close();
    await dir.delete(recursive: true);
  });
  test(
    'concurrent notebook writes commit in order and survive a failed save',
    () async {
      final nb = await storage.createNotebook(title: 'A');
      await Future.wait([
        for (var i = 0; i < 40; i++)
          storage.saveNotebook(nb.copyWith(title: 'edit $i')),
      ]);
      expect((await storage.loadNotebook(nb.id))!.title, 'edit 39');
      await expectLater(
        storage.saveNotebook(nb.copyWith(pages: [])),
        throwsFormatException,
      );
      expect((await storage.loadNotebook(nb.id))!.title, 'edit 39');
      await storage.saveNotebook(nb.copyWith(title: 'retry'));
      expect((await storage.loadNotebook(nb.id))!.title, 'retry');
      await Future.wait([
        storage.saveNotebook(nb),
        storage.permanentlyDeleteNotebook(nb.id),
      ]);
      expect(await storage.loadAllNotebooks(), isEmpty);
    },
  );
  test('invalid local names are rejected before file operations', () async {
    for (final name in [
      '',
      '.',
      '..',
      'a/b',
      r'a\b',
      'trailing.',
      'file:part',
    ]) {
      await expectLater(storage.getNotebookDir(name), throwsFormatException);
      await expectLater(
        storage.getAssetFile('book', name),
        throwsFormatException,
      );
    }
  });
  test('incomplete notebook records cannot open as an empty editor', () async {
    // Supply legacy files before the first database open.
    for (final id in ['mismatch', 'empty']) {
      final path = (await storage.getNotebookDir(id)).path;
      await File('$path/notebook.json').writeAsString(
        jsonEncode({
          'id': id == 'empty' ? id : 'another',
          'pages': id == 'empty'
              ? []
              : [
                  {'id': 'p'},
                ],
        }),
      );
    }
    expect(await storage.loadAllNotebooks(), isEmpty);
    expect(await storage.loadNotebook('empty'), isNull);
    expect(storage.recoveryWarnings, unorderedEquals(['mismatch', 'empty']));
  });
  test(
    'page anchors survive insert reorder delete undo and card edits',
    () async {
      final book = await storage.createNotebook(title: 'book');
      final pages = [book.pages.first, NotePage(id: 'B'), NotePage(id: 'C')];
      final links = PageLinks();
      var current = book.copyWith(
        pages: pages,
        flashcards: const [
          Flashcard(id: '1', front: 'Q', back: 'A', pageIndex: 1),
        ],
        recordings: const [
          AudioRecording(
            id: '1',
            title: 'Audio',
            fileName: 'audio.m4a',
            durationMs: 10,
            createdAtMs: 1,
            pageIndex: 2,
          ),
        ],
      );
      current = links.apply(current, [NotePage(id: 'D'), ...pages]);
      expect(current.flashcards.single.pageIndex, 2);
      expect(current.recordings.single.pageIndex, 3);
      current = links.apply(current, pages.reversed.toList());
      expect(current.recordings.single.pageIndex, 0);
      current = links.apply(current, [pages[0]]);
      expect(current.flashcards.single.pageIndex, 0);
      current = current.copyWith(
        flashcards: [current.flashcards.single.copyWith(front: 'edited')],
      );
      current = links.apply(current, pages);
      expect(current.flashcards.single.pageIndex, 1);
      expect(current.flashcards.single.front, 'edited');
      expect(current.recordings.single.pageIndex, 2);
    },
  );
  test('remote plaintext study endpoints rejected and loopback allowed', () {
    final settings = AppSettings(aiModel: 'study', aiApiKey: 'sample');
    expect(
      AiStudyService.setupIssue(
        settings.copyWith(aiEndpoint: 'http://example.org'),
      ),
      contains('HTTPS'),
    );
    expect(
      AiStudyService.setupIssue(
        settings.copyWith(aiEndpoint: 'http://localhost:8080', aiApiKey: ''),
      ),
      isNull,
    );
    expect(AiStudyService.setupIssue(settings), isNull);
  });
  test(
    'key migration stores only channel output and handles unavailable key',
    () async {
      const channel = MethodChannel('test/provider-key');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var available = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (!available) throw PlatformException(code: 'lost');
        return call.method == 'seal' ? 'opaque' : 'sample';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await storage.saveSettings(
        AppSettings(aiApiKey: 'sample', smartInkProtection: false),
      );
      final mobile = StorageService(customRootDir: dir, keyChannel: channel);
      expect((await mobile.loadSettings()).aiApiKey, 'sample');
      final file = File('${dir.path}/settings.json');
      expect(await file.readAsString(), isNot(contains('sample')));
      expect((await mobile.loadSettings()).aiApiKey, 'sample');
      available = false;
      final old = await mobile.loadSettings();
      expect(old.hasAiKey, isFalse);
      expect(old.smartInkProtection, isFalse);
      await expectLater(
        mobile.saveSettings(AppSettings(aiApiKey: 'new secret')),
        throwsA(isA<PlatformException>()),
      );
      expect(await file.readAsString(), isNot(contains('new secret')));
    },
  );
  test('missing PDF background prevents incomplete export', () async {
    await expectLater(
      PageExportRenderer.renderPageToPngBytes(
        NotePage(id: 'pdf', pdfBackgroundFile: 'missing.png'),
        resolveAssetFile: (name) => storage.getAssetFile('book', name),
      ),
      throwsA(isA<FileSystemException>()),
    );
  });
  testWidgets('closing recorder finishes a recording once on phone layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(340, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = (await tester.runAsync(
      () => storage.createNotebook(title: 'Audio'),
    ))!;
    final audio = _Audio();
    final saved = <AudioRecording>[];
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AudioRecorderBar(
            notebook: book,
            currentPageIndex: 0,
            storage: storage,
            audioService: audio,
            onRecordingAdded: saved.add,
            onRecordingDeleted: (_) {},
            onJumpToPage: (_) {},
            onClose: () {
              closed = true;
            },
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('Record'));
      for (
        var i = 0;
        i < 100 &&
            await (await storage.getNotebookAssetsDir(book.id)).list().isEmpty;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Close Audio Bar'));
      for (var i = 0; i < 100 && !closed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();
    expect(closed, isTrue);
    expect(saved, hasLength(1));
    expect(audio.stopped, 1);
    await tester.pumpWidget(const SizedBox());
    await audio.dispose();
  });
}
