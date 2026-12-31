import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/app_settings.dart';
import 'package:my_notes/services/ai_study_service.dart';
import 'package:my_notes/models/enums.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/models/study_models.dart';
import 'package:my_notes/services/backup_service.dart';
import 'package:my_notes/services/storage_service.dart';

void main() {
  late Directory tempRoot;
  late Directory restoreRoot;
  late StorageService storage;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('my_notes_test_');
    restoreRoot = await Directory.systemTemp.createTemp('my_notes_restore_');
    storage = StorageService(customRootDir: tempRoot);
  });

  tearDown(() async {
    await storage.close();
    if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    if (await restoreRoot.exists()) await restoreRoot.delete(recursive: true);
  });

  test('study helper needs page text and a configured model', () async {
    expect(AiStudyService.setupIssue(AppSettings()), contains('model'));
    await expectLater(
      AiStudyService.askStudyHelper(
        settings: AppSettings(),
        pageContextText: ' ',
        prompt: 'Summarize',
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'reason',
          contains('Add text'),
        ),
      ),
    );
  });

  test('only the original starter guide gets a covered answer', () async {
    final book = await storage.createNotebook(
      title: 'Quick Start & Study Guide',
    );
    final page = book.pages.single.copyWith(
      bookmarkTitle: 'Quick Guide',
      textBoxes: const [
        TextElement(
          id: 'a',
          x: 196,
          y: 36,
          text: 'Welcome to My Notes — 100% Free & Offline',
        ),
        TextElement(
          id: 'b',
          x: 205,
          y: 120,
          text:
              '• Stylus + Palm Rejection: Turn on Palm Rejection in the top bar so your palm rests comfortably while writing.\n'
              '• Hold-to-Snap Shapes: Pause briefly at the end of a line, circle, rectangle, or triangle to snap it cleanly.\n'
              '• Active Recall Tape: Cover key answers with Study Tape, then switch to Study Mode to tap and quiz yourself!',
        ),
      ],
      stickyNotes: const [
        StickyNoteElement(
          id: 'c',
          x: 205,
          y: 360,
          text:
              'Try Study Mode!\nTap the purple tape below to reveal the hidden term.',
        ),
      ],
      tapes: const [
        RecallTapeElement(id: 'd', x: 205, y: 540, width: 250, height: 36),
      ],
    );
    await storage.saveNotebook(book.copyWith(pages: [page]));
    final upgraded = (await storage.loadAllNotebooks()).single;
    expect(upgraded.guideVersion, isNotNull);
    await storage.saveNotebook(upgraded);
    expect((await storage.loadNotebook(book.id))!.guideVersion, upgraded.guideVersion);
    final guide = upgraded.pages.single;
    expect(guide.textBoxes.first.text, 'Welcome to My Notes');
    expect(guide.textBoxes.last.text, 'Hold Snap');
    expect(
      guide.tapes.single.rect.contains(guide.textBoxes.last.rect.center),
      isTrue,
    );
    final edit = page.copyWith(
      textBoxes: [
        page.textBoxes.first,
        page.textBoxes.last.copyWith(text: 'Personal notes'),
      ],
    );
    await storage.saveNotebook(book.copyWith(pages: [edit]));
    expect(
      (await storage.loadNotebook(book.id))!.pages.single.textBoxes.last.text,
      'Personal notes',
    );
  });

  test(
    'saves, reloads, searches, duplicates, and restores zip backups',
    () async {
      final folder = FolderItem(
        id: 'f1',
        name: 'Physics',
        colorValue: 0xFF2563EB,
        createdAtMs: 1000,
      );
      await storage.saveFolders([folder]);

      var nb = await storage.createNotebook(
        title: 'Thermodynamics',
        folderId: folder.id,
        tags: ['exam', 'ch3'],
        template: PaperTemplate.cornell,
        paperColor: PaperColorPreset.cream,
      );

      final updatedPage = nb.pages.first.copyWith(
        ocrText: 'Carnot efficiency equation',
        strokes: [
          InkStroke(
            id: 'st1',
            tool: PenToolType.fountain,
            colorValue: 0xFF1A1D24,
            width: 3.5,
            points: const [
              StrokePoint(x: 40, y: 80, pressure: 0.4),
              StrokePoint(x: 160, y: 110, pressure: 0.8),
            ],
          ),
        ],
        stickyNotes: const [
          StickyNoteElement(
            id: 'sn1',
            x: 100,
            y: 200,
            text: 'Remember Kelvin temperature!',
          ),
        ],
        tapes: const [
          RecallTapeElement(id: 'tp1', x: 50, y: 300, width: 140, height: 32),
        ],
      );

      nb = nb.copyWith(
        pages: [updatedPage],
        flashcards: const [
          Flashcard(
            id: 'fc1',
            front: 'First Law?',
            back: 'Energy conservation',
          ),
        ],
      );
      await storage.saveNotebook(nb);

      // Search covers OCR text + sticky note + flashcards + tags
      final loaded = await storage.loadNotebook(nb.id);
      expect(loaded, isNotNull);
      expect(loaded!.fullSearchText.contains('carnot'), isTrue);
      expect(loaded.fullSearchText.contains('kelvin'), isTrue);
      expect(loaded.fullSearchText.contains('energy conservation'), isTrue);
      expect(loaded.pages.first.tapes.length, 1);

      // Full library zip backup & restore into fresh StorageService
      final zipPath = '${tempRoot.path}${Platform.pathSeparator}backup.zip';
      final backupSvc = BackupService(storage);
      await backupSvc.exportFullLibraryZip(zipPath);

      await storage.close();
      final restoreStorage = StorageService(customRootDir: restoreRoot);
      addTearDown(restoreStorage.close);
      final restoreSvc = BackupService(restoreStorage);
      final importRes = await restoreSvc.importBackupZip(zipPath);
      expect(importRes.importedNotebooks, 1);
      expect(importRes.importedFolders, 1);

      final restoredNotebooks = await restoreStorage.loadAllNotebooks();
      expect(restoredNotebooks.length, 1);
      expect(restoredNotebooks.first.title, 'Thermodynamics');
      expect(restoredNotebooks.first.pages.first.strokes.length, 1);
      expect(restoredNotebooks.first.flashcards.length, 1);
    },
  );
}
