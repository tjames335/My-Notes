import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/ink_models.dart';
import 'package:my_notes/models/enums.dart';
import 'package:my_notes/models/note_page.dart';
import 'package:my_notes/models/study_models.dart';
import 'package:my_notes/services/storage_service.dart';
import 'package:my_notes/services/backup_service.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory dir;
  late StorageService storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('notes_drift_');
    storage = StorageService(customRootDir: dir);
  });
  tearDown(() async {
    await storage.close();
    await dir.delete(recursive: true);
  });

  test(
    '1.0.13 migration, lazy loading, FTS, incremental writes and restart',
    () async {
      final book = Notebook(
        id: 'existing',
        title: 'Physics',
        createdAtMs: 1,
        updatedAtMs: 2,
        tags: ['class'],
        folderId: 'f',
        lastOpenedPage: 40,
        recordings: const [
          AudioRecording(
            id: 'a',
            fileName: 'clip.m4a',
            title: 'class',
            durationMs: 10,
            createdAtMs: 1,
            pageIndex: 40,
          ),
        ],
        flashcards: const [
          Flashcard(id: 'c', front: 'Q', back: 'A', pageIndex: 40),
        ],
        pages: [
          for (var i = 0; i < 100; i++)
            NotePage(
              id: 'p$i',
              ocrText: 'Entropy $i မြန်မာ',
              strokes: [
                InkStroke(
                  id: 's',
                  tool: PenToolType.fountain,
                  colorValue: 7,
                  width: 2,
                  points: const [StrokePoint(x: 1, y: 2, pressure: 0.43)],
                ),
              ],
            ),
        ],
      );
      final file = File(
        '${(await storage.getNotebookDir(book.id)).path}/notebook.json',
      );
      await file.writeAsString(jsonEncode(book.toJson()));
      final original = await file.readAsString();
      await (await storage.getAssetFile(
        book.id,
        'clip.m4a',
      )).writeAsBytes([1, 2, 3]);
      await File('${dir.path}/folders.json').writeAsString(
        jsonEncode([
          const FolderItem(
            id: 'f',
            name: 'School',
            colorValue: 1,
            createdAtMs: 1,
          ).toJson(),
        ]),
      );
      final summary = (await storage.loadSummaries()).single;
      expect(summary.pages, isEmpty);
      expect(summary.pageCount, 100);
      expect((await storage.loadFolders()).single.name, 'School');
      expect((await storage.loadNotebook(book.id))!.toJson(), book.toJson());
      expect(await storage.searchPages('TROPY 40'), contains(book.id));
      expect(await storage.searchPages('မြန်မာ'), contains(book.id));
      expect(await storage.searchPages('py'), contains(book.id));
      await storage.saveNotebook(summary.copyWith(isFavorite: true));
      final current = (await storage.loadNotebook(book.id, lazy: true))!;
      expect(current.pages.where((p) => !p.deferred), hasLength(6));
      expect(current.isFavorite, isTrue);
      final db = sqlite3.open('${dir.path}/notes.db');
      try {
        db.execute('CREATE TABLE touched(id TEXT)');
        db.execute(
          'CREATE TRIGGER edits AFTER UPDATE OF content ON pages BEGIN INSERT INTO touched VALUES(new.id); END',
        );
        final pages = [...current.pages];
        pages[40] = pages[40].copyWith(ocrText: 'New keyword');
        await storage.saveNotebook(current.copyWith(pages: pages));
        expect(db.select('SELECT id FROM touched').map((r) => r['id']), [
          'p40',
        ]);
        expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
      } finally {
        db.close();
      }
      expect(await storage.searchPages('entropy 40'), isEmpty);
      expect(await storage.searchPages('keyword'), contains(book.id));
      await storage.close();
      final saved = (await storage.loadNotebook(book.id))!;
      expect(saved.pages[40].ocrText, 'New keyword');
      expect(saved.pages.last.toJson(), book.pages.last.toJson());
      expect(await file.readAsString(), original);
      expect(
        await (await storage.getAssetFile(book.id, 'clip.m4a')).readAsBytes(),
        [1, 2, 3],
      );
      expect((await storage.loadAllNotebooks()).length, 1);
    },
  );

  test(
    'damaged final record does not publish earlier notebooks or folders',
    () async {
      final existing = await storage.createNotebook(title: 'Keep');
      final archive = Archive();
      void add(String name, Object value) {
        final bytes = utf8.encode(jsonEncode(value));
        archive.addFile(ArchiveFile(name, bytes.length, bytes));
      }

      add('folders.json', [
        {'id': 'other', 'name': 'New'},
      ]);
      add('notebooks/ok/notebook.json', existing.copyWith(id: 'ok').toJson());
      add('notebooks/bad/notebook.json', {'id': 'bad', 'pages': []});
      final zip = await File(
        '${dir.path}/bad.zip',
      ).writeAsBytes(ZipEncoder().encode(archive));
      await expectLater(
        BackupService(storage).importBackupZip(zip.path),
        throwsFormatException,
      );
      expect((await storage.loadAllNotebooks()).single.id, existing.id);
      expect(await storage.loadFolders(), isEmpty);
    },
  );

  test('PDF source and edits survive ZIP without unused assets', () async {
    final book = await storage.createNotebook(title: 'PDF');
    final page = book.pages.single.copyWith(
      pdfBackgroundFile: 'source-abc.pdf.0.png',
    );
    final edited = book.copyWith(pages: [page]);
    await storage.saveNotebook(edited);
    for (final name in ['source-abc.pdf', 'unused.jpg']) {
      await (await storage.getAssetFile(
        book.id,
        name,
      )).writeAsBytes([1, 2, 3, 4]);
    }
    final service = BackupService(storage);
    final zip = await service.exportNotebookZip(edited, '${dir.path}/pdf.zip');
    await service.importBackupZip(zip.path);
    final copy = (await storage.loadAllNotebooks()).firstWhere(
      (b) => b.id != book.id,
    );
    expect(
      await (await storage.getAssetFile(
        copy.id,
        'source-abc.pdf',
      )).readAsBytes(),
      [1, 2, 3, 4],
    );
    expect(
      await (await storage.getAssetFile(copy.id, 'unused.jpg')).exists(),
      isFalse,
    );
  });

  test('lasso removes only the deleted handwriting search text', () {
    InkStroke stroke(String id) => InkStroke(
      id: id,
      tool: PenToolType.fountain,
      colorValue: 1,
      width: 1,
      points: const [StrokePoint(x: 1, y: 2)],
    );
    final a = stroke('a'), b = stroke('b');
    final page = NotePage(
      id: 'p',
      strokes: [a, b],
      conversions: [
        InkConversion('deleted', {'a'}, [a], a.points.first),
      ],
      ocrText: 'deleted retained',
    );
    final result = page.copyWith(strokes: [b]);
    expect(result.searchableText.trim(), 'retained');
    expect(result.conversions, isEmpty);
  });

  test(
    'removed files remain available while another page references them',
    () async {
      final book = await storage.createNotebook(title: 'Assets');
      const image = ImageElement(
        id: 'i',
        x: 1,
        y: 2,
        width: 3,
        height: 4,
        imageFileName: 'shared.png',
      );
      final asset = await storage.getAssetFile(book.id, 'shared.png');
      await asset.writeAsBytes([1, 2, 3]);
      final page = book.pages.single.copyWith(images: [image]);
      await storage.saveNotebook(
        book.copyWith(
          pages: [
            page,
            page.copyWith(id: 'other'),
          ],
        ),
      );
      await storage.saveNotebook(book.copyWith(pages: [page]));
      await storage.collectRemovedAssets(book.id, {'shared.png'});
      expect(await asset.exists(), isTrue);
      await storage.saveNotebook(book);
      await storage.collectRemovedAssets(book.id, {'shared.png'});
      expect(await asset.exists(), isFalse);
    },
  );

  test(
    'restoring legacy ZIP twice keeps every copy and updates search after deletion',
    () async {
      final book = await storage.createNotebook(
        title: 'Original',
        tags: ['unique keyword'],
      );
      final data = utf8.encode(jsonEncode(book.toJson()));
      final zip = Archive()
        ..addFile(ArchiveFile('notebook.json', data.length, data));
      final path = await File(
        '${dir.path}/legacy.zip',
      ).writeAsBytes(ZipEncoder().encode(zip));
      final backup = BackupService(storage);
      await backup.importBackupZip(path.path);
      await backup.importBackupZip(path.path);
      expect(
        (await storage.loadSummaries()).map((b) => b.id).toSet(),
        hasLength(3),
      );
      expect(await storage.searchPages('unique keyword'), hasLength(3));
      await storage.permanentlyDeleteNotebook(book.id);
      await storage.close();
      expect(await storage.searchPages('unique keyword'), hasLength(2));
      expect(await storage.loadNotebook(book.id), isNull);
    },
  );
}
