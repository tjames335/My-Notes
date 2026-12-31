import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/main.dart';
import 'package:my_notes/models/study_models.dart';
import 'package:my_notes/services/storage_service.dart';
import 'package:my_notes/utils/library_names.dart';

void main() {
  const folder = FolderItem(id: 'a', name: 'School', createdAtMs: 1);

  test('numbered names, Burmese, sibling folders and legacy duplicates', () {
    expect(nameSuggestion('မြန်မာစာ', ['မြန်မာစာ']), 'မြန်မာစာ (1)');
    expect(
      nameSuggestion('Maths (1)', ['maths (1)', 'Maths (3)']),
      'Maths (2)',
    );
    final nested = folder.copyWith(id: 'b', parentId: 'a', name: 'Class');
    expect(folderSuggestion([folder, nested], ' school '), 'school (1)');
    expect(folderSuggestion([folder, nested], 'Class'), isNull);
    expect(
      folderSuggestion([folder, nested], 'School', existing: nested),
      isNull,
    );
    expect(
      folderSuggestion(
        [folder, folder.copyWith(id: 'c')],
        'School',
        existing: folder,
      ),
      isNull,
    );
  });

  StorageService temporaryLibrary() {
    final dir = Directory.systemTemp.createTempSync('name_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final storage = StorageService(customRootDir: dir);
    addTearDown(storage.close);
    return storage;
  }

  test(
    'create, move, duplicate, trash and restore preserve existing books',
    () async {
      final storage = temporaryLibrary();
      final book = await storage.createNotebook(title: 'Maths');
      final other = await storage.createNotebook(title: 'Maths', folderId: 'a');
      expect(other.title, 'Maths');
      expect(
        notebookSuggestion([book, other], 'Maths', null, existing: other),
        'Maths (1)',
      );
      expect(
        notebookSuggestion([book, other], 'Maths', 'a', existing: other),
        isNull,
      );
      final copies = await Future.wait([
        storage.duplicateNotebook(book),
        storage.createNotebook(title: 'Maths'),
      ]);
      expect(
        copies.map((n) => n.title),
        unorderedEquals(['Maths (1)', 'Maths (2)']),
      );
      await storage.saveNotebook(book.copyWith(isTrashed: true));
      final replacement = await storage.createNotebook(title: ' maths ');
      expect(replacement.title, 'maths');
      final restored = await storage.saveWithAvailableTitle(book);
      expect(restored.title, 'Maths (3)');
      expect((await storage.loadNotebook(replacement.id))!.title, 'maths');
      expect(
        (await storage.createNotebook(title: '')).title,
        'Untitled Notebook',
      );
      expect(
        (await storage.createNotebook(title: ' ')).title,
        'Untitled Notebook (1)',
      );
    },
  );

  testWidgets(
    'conflicts block saving until a suggestion or custom name is used',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final storage = temporaryLibrary();
      await tester.runAsync(() async {
        await storage.saveFolders([folder]);
        await storage.createNotebook(title: 'Maths');
      });
      await tester.pumpWidget(MyNotesApp(storage: storage));
      for (var i = 0; i < 80 && find.text('Maths').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      Future<void> tap(Finder target) async {
        await tester.tap(target.first);
        await tester.pumpAndSettle();
      }

      final input = find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          )
          .first;
      bool enabled(String label) =>
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, label))
              .onPressed !=
          null;
      await tap(find.text('New Notebook'));
      await tester.enterText(input, ' maths ');
      await tester.pumpAndSettle();
      expect(enabled('Create & Open'), isFalse);
      await tap(find.text('Use “maths (1)”'));
      expect(enabled('Create & Open'), isTrue);
      expect(find.text('maths (1)'), findsOneWidget);
      await tap(find.text('Cancel'));
      await tap(find.byTooltip('New Folder'));
      await tester.enterText(input, ' SCHOOL ');
      await tester.pumpAndSettle();
      expect(enabled('Save'), isFalse);
      expect(find.text('Use “SCHOOL (1)”'), findsOneWidget);
      await tester.enterText(input, 'Work');
      await tester.pumpAndSettle();
      expect(enabled('Save'), isTrue);
      await tap(find.text('Cancel'));
    },
  );
}
