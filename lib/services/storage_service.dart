import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'notes_database.dart';
import 'handwriting_recognizer.dart';
import '../models/app_settings.dart';
import '../models/enums.dart';
import '../models/ink_models.dart';
import '../models/note_page.dart';
import '../models/study_models.dart';
import '../utils/library_names.dart';

class StorageService {
  StorageService({this.customRootDir, MethodChannel? keyChannel})
    : _keyChannel =
          keyChannel ??
          (Platform.isAndroid
              ? const MethodChannel('notes/provider-key')
              : null);
  final MethodChannel? _keyChannel;
  Future<String> _key(String method, String value, String endpoint) async {
    final output = await _keyChannel!.invokeMethod<String>(method, {
      'value': value,
      'endpoint': endpoint,
    });
    if (output == null || output.isEmpty) {
      throw StateError('Provider key unavailable');
    }
    return output;
  }

  static const _settingsFile = 'settings.json';
  static const _caseFile = 'letter-shapes-v1.json';

  Future<Map<String, dynamic>> readLetterShapes() async {
    final file = File('${(await getRootDir()).path}/$_caseFile');
    if (!await file.exists() || await file.length() > 512 * 1024) return {};
    try {
      final data = jsonDecode(await file.readAsString());
      return data is Map<String, dynamic> ? data : {};
    } on FormatException {
      return {};
    }
  }

  Future<void> writeLetterShapes(Map<String, dynamic> data) =>
      _serialize(_caseFile, () async {
        final file = File('${(await getRootDir()).path}/$_caseFile');
        await _atomicWriteString(file, jsonEncode(data));
      });

  Future<({Json shapes, bool hasWords})> openCaseMemory() async =>
      (await _database).openCaseMemory(() async {
        final legacy = LetterCaseProfile()..load(await readLetterShapes());
        return legacy.toJson();
      });

  Future<Map<String, String>> casePatterns(List<String> keys) async =>
      (await _database).casePatterns(keys);

  Future<void> saveCaseMemory(Json? shapes, Map<String, String?> changes) async =>
      (await _database).saveCaseMemory(shapes, changes);

  Future<void> resetCaseMemory() async {
    final db = await _database;
    // Clear any pre-migration copy as well. The committed profile row
    // prevents the old file from ever being imported a second time.
    final file = File('${(await getRootDir()).path}/$_caseFile');
    if (await file.exists()) await writeLetterShapes({});
    await db.saveCaseMemory({}, {}, reset: true);
  }
  static const _initializedFile = '.initialized';
  static const _uuid = Uuid();

  final Directory? customRootDir;
  Directory? _rootDir;
  final Map<String, Future<void>> _writeQueue = {};

  Future<Directory> getRootDir() async {
    if (_rootDir != null) return _rootDir!;
    if (customRootDir != null) {
      _rootDir = customRootDir;
    } else {
      final docs = await getApplicationDocumentsDirectory();
      _rootDir = Directory('${docs.path}${Platform.pathSeparator}my_notes');
    }
    if (!await _rootDir!.exists()) {
      await _rootDir!.create(recursive: true);
    }
    final notebooksDir = await getNotebooksDir();
    if (!await notebooksDir.exists()) {
      await notebooksDir.create(recursive: true);
    }
    return _rootDir!;
  }

  Future<Directory> getNotebooksDir() async {
    final root = _rootDir ?? await getRootDir();
    return Directory('${root.path}${Platform.pathSeparator}notebooks');
  }

  static void validateName(String value) {
    if (value.trim().isEmpty ||
        value == '.' ||
        value.endsWith('.') ||
        value.trim() != value ||
        RegExp(r'[/\\:\x00-\x1F]').hasMatch(value)) {
      throw const FormatException('Invalid local file name');
    }
  }

  Future<T> _serialize<T>(String key, Future<T> Function() task) async {
    final previous = _writeQueue[key] ?? Future<void>.value();
    final result = previous.then((_) => task());
    final done = result.then<void>((_) {}, onError: (Object _) {});
    _writeQueue[key] = done;
    try {
      return await result;
    } finally {
      if (identical(_writeQueue[key], done)) _writeQueue.remove(key);
    }
  }

  Future<Directory> getNotebookDir(String notebookId) async {
    validateName(notebookId);
    final notebooksDir = await getNotebooksDir();
    final dir = Directory(
      '${notebooksDir.path}${Platform.pathSeparator}$notebookId',
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> getNotebookAssetsDir(String notebookId) async {
    final nbDir = await getNotebookDir(notebookId);
    final assets = Directory('${nbDir.path}${Platform.pathSeparator}assets');
    if (!await assets.exists()) {
      await assets.create(recursive: true);
    }
    return assets;
  }

  Future<File> getAssetFile(String notebookId, String fileName) async {
    validateName(fileName);
    final match = _virtualPdf.firstMatch(fileName);
    if (match != null) {
      validateName(notebookId);
      return _serialize('pdf:$notebookId:$fileName', () async {
        final source = await getAssetFile(notebookId, match[1]!);
        final dir = Directory(
          '${(await getTemporaryDirectory()).path}/pdf-cache/$notebookId',
        );
        await dir.create(recursive: true);
        final cached = File('${dir.path}/$fileName');
        if (await cached.exists()) return cached;
        final tmp = File('${cached.path}.${_uuid.v4()}.tmp');
        try {
          final ok = await pdfChannel.invokeMethod<bool>('render', {
            'path': source.path,
            'page': int.parse(match[2]!),
            'output': tmp.path,
          });
          if (ok != true || !await tmp.exists()) {
            throw StateError('PDF page render failed for $fileName');
          }
          return await tmp.rename(cached.path);
        } finally {
          if (await tmp.exists()) await tmp.delete();
        }
      });
    }
    final assets = await getNotebookAssetsDir(notebookId);
    return File('${assets.path}${Platform.pathSeparator}$fileName');
  }

  Future<AppSettings> loadSettings() async {
    final file = File(
      '${(await getRootDir()).path}${Platform.pathSeparator}$_settingsFile',
    );
    if (!await file.exists()) return AppSettings();
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is Map<String, dynamic>) {
        final settings = AppSettings.fromJson(data);
        if (_keyChannel != null) {
          final sealed = data['protectedKey'];
          if (sealed is String) {
            try {
              return settings.copyWith(
                aiApiKey: await _key('open', sealed, settings.aiEndpoint),
              );
            } catch (_) {
              return settings.copyWith(aiApiKey: '');
            }
          }
          if (settings.hasAiKey) {
            try {
              await saveSettings(settings);
            } catch (_) {
              // Keep the existing settings file intact on transient sealing failures.
            }
          }
        }
        return settings;
      }
    } catch (_) {}
    return AppSettings();
  }

  Future<void> saveSettings(AppSettings settings) =>
      _serialize('settings', () async {
        final data = settings.toJson();
        if (_keyChannel != null) {
          data.remove('aiApiKey');
          if (settings.hasAiKey) {
            data['protectedKey'] = await _key(
              'seal',
              settings.aiApiKey,
              settings.aiEndpoint,
            );
          }
        }
        final encoded = jsonEncode(data);
        final file = File(
          '${(await getRootDir()).path}${Platform.pathSeparator}$_settingsFile',
        );
        await _atomicWriteString(file, encoded);
      });

  Future<NotesDatabase>? _opening;
  final recoveryWarnings = <String>[];
  Future<NotesDatabase> get _database => _opening ??= _open().catchError(
    (Object error, StackTrace trace) {
      _opening = null;
      Error.throwWithStackTrace(error, trace);
    },
  );

  Future<void> close() async {
    final opening = _opening;
    _opening = null;
    if (opening != null) await (await opening).close();
  }

  Future<NotesDatabase> _open() async {
    final root = await getRootDir();
    recoveryWarnings.clear();
    final db = NotesDatabase(File('${root.path}/notes.db'));
    try {
      final done = {
        for (final r in await db.rows('SELECT source FROM migrated'))
          r.read<String>('source'),
      };
      final folders = File('${root.path}/folders.json');
      if (!done.contains('folders') && await folders.exists()) {
        try {
          final data = (jsonDecode(await folders.readAsString()) as List)
              .cast<Json>()
              .map(FolderItem.fromJson)
              .toList();
          await db.transaction(() async {
            final existing = await db.folders();
            await db.putFolders([
              ...existing,
              ...data.where((f) => !existing.any((e) => e.id == f.id)),
            ]);
            await db.customStatement("INSERT INTO migrated VALUES('folders')");
          });
        } on FormatException {
          recoveryWarnings.add('folders.json');
        } on TypeError {
          recoveryWarnings.add('folders.json');
        }
      }
      await for (final dir in (await getNotebooksDir()).list(
        followLinks: false,
      )) {
        if (dir is! Directory) continue;
        final name = dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        final key = 'book:$name';
        if (done.contains(key)) continue;
        final file = File('${dir.path}/notebook.json');
        if (!await file.exists()) continue;
        try {
          final raw = jsonDecode(await file.readAsString()) as Json;
          final book = validatedBook(raw);
          if (book.id != name) {
            throw const FormatException('Notebook ID mismatch');
          }
          await db.transaction(() async {
            await db.put(book, insertOnly: true);
            final check = await db.readBook(name);
            if (check == null ||
                jsonEncode(check.toJson()) != jsonEncode(book.toJson())) {
              throw StateError('Migration verification failed for $name');
            }
            await db.customStatement('INSERT INTO migrated VALUES(?)', [key]);
          });
        } on FormatException {
          recoveryWarnings.add(name);
        } on TypeError {
          recoveryWarnings.add(name);
        } on StateError {
          recoveryWarnings.add(name);
        }
      }
      return db;
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  Notebook validatedBook(Json raw) {
    void requireRecords(Json data, List<String> fields) {
      for (final key in fields) {
        final items = data[key];
        if (items != null && (items is! List || items.any((e) => e is! Json))) {
          throw FormatException('Invalid $key records');
        }
      }
    }

    void validateInk(Json owner, String field) {
      requireRecords(owner, [field]);
      for (final stroke in (owner[field] as List? ?? const []).cast<Json>()) {
        requireRecords(stroke, ['points']);
        if (stroke['points'] == null) throw const FormatException('Missing stroke points');
        for (final point in (stroke['points'] as List).cast<Json>()) {
          for (final axis in ['x', 'y']) {
            final value = point[axis];
            if (value is! num || !value.isFinite) {
              throw const FormatException('Invalid stroke coordinates');
            }
          }
        }
      }
    }

    requireRecords(raw, ['pages', 'flashcards', 'recordings']);
    for (final page in (raw['pages'] as List? ?? const []).cast<Json>()) {
      requireRecords(page, [
        'strokes',
        'inkConversions',
        'shapes',
        'textBoxes',
        'stickyNotes',
        'images',
        'tapes',
      ]);
      validateInk(page, 'strokes');
      for (final box in (page['textBoxes'] as List? ?? const []).cast<Json>()) {
        validateInk(box, 'originalInk');
      }
      for (final conversion in (page['inkConversions'] as List? ?? const []).cast<Json>()) {
        validateInk(conversion, 'source');
      }
      final pdfHeight = page['pdfHeight'];
      if (pdfHeight != null && (pdfHeight is! num || !pdfHeight.isFinite || pdfHeight <= 0)) {
        throw const FormatException('Invalid PDF height');
      }
    }
    final book = Notebook.fromJson(raw);
    validateName(book.id);
    if (book.pages.isEmpty ||
        book.pages.length != (raw['pages'] as List).length ||
        book.pages.any(
          (p) =>
              p.id.isEmpty ||
              !p.width.isFinite ||
              !p.height.isFinite ||
              p.width <= 0 ||
              p.height <= 0,
        ) ||
        book.pages.map((p) => p.id).toSet().length != book.pages.length) {
      throw const FormatException('Invalid pages');
    }
    for (final name in assetNames(book)) {
      validateName(name);
    }
    return book;
  }

  Set<String> assetNames(Notebook book) => {
    for (final r in book.recordings) r.fileName,
    for (final page in book.pages) ...[
      if (page.pdfBackgroundFile != null) sourceAsset(page.pdfBackgroundFile!),
      for (final image in page.images) image.imageFileName,
    ],
  };

  static const pdfChannel = MethodChannel('notes/pdf');
  static final _virtualPdf = RegExp(r'^(source-[a-f0-9-]+\.pdf)\.(\d+)\.png$');
  String sourceAsset(String name) => _virtualPdf.firstMatch(name)?[1] ?? name;

  Future<List<FolderItem>> loadFolders() async => (await _database).folders();
  Future<void> saveFolders(List<FolderItem> folders) =>
      _serialize('folders', () async {
        final db = await _database;
        await db.transaction(() => db.putFolders(folders));
      });

  Future<List<Notebook>> loadSummaries() async {
    final db = await _database;
    await _seedStarterDataIfNeeded();
    return db.summaries();
  }

  Future<Set<String>> searchPages(String text) async =>
      (await _database).matching(text.toLowerCase());

  Future<List<Notebook>> loadAllNotebooks() async {
    final books = <Notebook>[];
    for (final summary in await loadSummaries()) {
      final book = await loadNotebook(summary.id);
      if (book != null) books.add(book);
    }
    return books;
  }

  Future<Notebook?> loadNotebook(String notebookId, {bool lazy = false}) =>
      _serialize('book:$notebookId', () async {
        validateName(notebookId);
        final db = await _database;
        final book = await db.transaction(
          () => db.readBook(notebookId, lazy: lazy),
        );
        if (book == null) return null;
        db.remember(notebookId, book.pages);
        return _upgradeLegacyGuide(book);
      });

  Future<List<NotePage>> loadPages(String id, List<String> ids) =>
      _serialize('book:$id', () async {
        final db = await _database;
        final pages = await db.fetch(id, ids);
        db.remember(id, pages);
        return pages;
      });

  Future<void> saveNotebook(Notebook notebook) =>
      _serialize('book:${notebook.id}', () async {
        validateName(notebook.id);
        final db = await _database;
        await db.transaction(() => db.put(notebook));
        if (notebook.summaryCount == null) {
          db.remember(notebook.id, notebook.pages);
        }
      });

  Future<void> restoreBooks(List<Notebook> books, List<FolderItem> folders) =>
      _serialize('folders', () async {
        final db = await _database;
        await db.transaction(() async {
          final existing = await db.folders();
          await db.putFolders([
            ...existing,
            ...folders.where((f) => !existing.any((e) => e.id == f.id)),
          ]);
          for (final book in books) {
            await db.put(book, insertOnly: true);
          }
        });
      });

  // Serialize name selection with insertion for rapid consecutive creations.
  Future<Notebook> saveWithAvailableTitle(Notebook book) =>
      _serialize('library-names', () async {
        final title = notebookSuggestion(
          await (await _database).summaries(),
          book.title,
          book.folderId,
        );
        final result = title == null ? book : book.copyWith(title: title);
        await saveNotebook(result);
        return result;
      });

  Future<Notebook> createNotebook({
    required String title,
    String? folderId,
    List<String> tags = const [],
    PaperTemplate template = PaperTemplate.ruled,
    PaperColorPreset paperColor = PaperColorPreset.white,
    PageSizePreset sizePreset = PageSizePreset.a4Portrait,
    NotebookCover cover = const NotebookCover(),
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final page = NotePage(
      id: _uuid.v4(),
      width: sizePreset.width,
      height: sizePreset.height,
      template: template,
      paperColor: paperColor,
    );
    final nb = Notebook(
      id: _uuid.v4(),
      title: notebookTitle(title),
      folderId: folderId,
      tags: tags,
      cover: cover,
      defaultTemplate: template,
      defaultPaperColor: paperColor,
      pageWidth: sizePreset.width,
      pageHeight: sizePreset.height,
      pages: [page],
      createdAtMs: now,
      updatedAtMs: now,
    );
    return saveWithAvailableTitle(nb);
  }

  // Called after leaving the editor. Only collect files explicitly removed
  // during this session, never unknown files or assets of legacy JSON copies.
  Future<void> collectRemovedAssets(String id, Set<String> removed) =>
      _serialize('book:$id', () async {
        if (removed.isEmpty) return;
        try {
          validateName(id);
          final notebooksDir = await getNotebooksDir();
          final dir = Directory(
            '${notebooksDir.path}${Platform.pathSeparator}$id',
          );
          final original = File('${dir.path}/notebook.json');
          if (await original.exists()) {
            removed.removeAll(
              assetNames(
                validatedBook(jsonDecode(await original.readAsString()) as Json),
              ),
            );
          }
          if (removed.isEmpty) return;
          final db = await _database;
          final current = await db.transaction(() => db.readBook(id));
          if (current == null) return;
          removed.removeAll(assetNames(current));
          for (final name in removed) {
            final file = await getAssetFile(id, name);
            if (await file.exists()) await file.delete();
          }
          if (customRootDir == null) {
            final cacheDir = Directory(
              '${(await getTemporaryDirectory()).path}/pdf-cache/$id',
            );
            if (await cacheDir.exists()) {
              await for (final entry in cacheDir.list(followLinks: false)) {
                if (entry is! File) continue;
                final base = entry.uri.pathSegments.last;
                if (removed.contains(sourceAsset(base))) {
                  await entry.delete();
                }
              }
            }
          }
        } on Object {
          // A failed cleanup must never prevent access to a saved notebook.
        }
      });

  Future<Notebook> duplicateNotebook(Notebook source) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final newId = _uuid.v4();
    final notebooksDir = await getNotebooksDir();
    final targetDir = Directory(
      '${notebooksDir.path}${Platform.pathSeparator}$newId',
    );
    try {
      final fullSource = source.pages.any((p) => p.deferred)
          ? (await loadNotebook(source.id) ?? source)
          : source;
      final sourceAssets = await getNotebookAssetsDir(fullSource.id);
      final targetAssets = await getNotebookAssetsDir(newId);
      for (final name in assetNames(fullSource)) {
        validateName(name);
        await File(
          '${sourceAssets.path}/$name',
        ).copy('${targetAssets.path}/$name');
      }
      final clonedPages = fullSource.pages
          .map((p) => p.copyWith(id: _uuid.v4()))
          .toList();
      final cloned = fullSource.copyWith(
        id: newId,
        createdAtMs: now,
        updatedAtMs: now,
        pages: clonedPages,
      );
      return await saveWithAvailableTitle(cloned);
    } catch (_) {
      if (await targetDir.exists()) await targetDir.delete(recursive: true);
      rethrow;
    }
  }

  Future<void> permanentlyDeleteNotebook(String notebookId) => _serialize(
    'book:$notebookId',
    () async {
      validateName(notebookId);
      final db = await _database;
      await db.transaction(() async {
        await db.customStatement('DELETE FROM books WHERE id=?', [notebookId]);
        await db.customStatement('INSERT OR IGNORE INTO migrated VALUES(?)', [
          'book:$notebookId',
        ]);
      });
      db.forget(notebookId);
      final notebooksDir = await getNotebooksDir();
      final dir = Directory(
        '${notebooksDir.path}${Platform.pathSeparator}$notebookId',
      );
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
      if (customRootDir == null) {
        final cacheDir = Directory(
          '${(await getTemporaryDirectory()).path}/pdf-cache/$notebookId',
        );
        if (await cacheDir.exists()) {
          await cacheDir.delete(recursive: true);
        }
      }
    },
  );

  Future<void> _atomicWriteString(File target, String content) async {
    final tmp = File('${target.path}.${_uuid.v4().substring(0, 6)}.tmp');
    try {
      await tmp.writeAsString(content, flush: true);
      // Replace in the same directory so readers never see a delete/rename gap.
      await tmp.rename(target.path);
    } finally {
      if (await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }
    }
  }

  static const _guideVersion = 1;
  static const _guideTitle = 'Quick Start & Study Guide';

  // Only releases predating guide metadata require a content fingerprint.
  // Never infer ownership from a title alone or replace an edited page.
  Notebook _upgradeLegacyGuide(Notebook book) {
    if (book.guideVersion != null ||
        book.title != _guideTitle ||
        book.updatedAtMs != book.createdAtMs ||
        book.pages.length != 1) {
      return book;
    }
    final page = book.pages.single;
    if (page.deferred || page.conversions.isNotEmpty) return book;
    if (page.bookmarkTitle == 'Quick Guide' && page.textBoxes.length == 3) {
      final instructions = page.textBoxes[1];
      const current = _guideInstructions;
      if (instructions.text ==
          current.replaceFirst('1.2 seconds', 'half a second')) {
        final boxes = [...page.textBoxes];
        boxes[1] = instructions.copyWith(text: current);
        return book.copyWith(
          guideVersion: _guideVersion,
          pages: [page.copyWith(textBoxes: boxes)],
        );
      }
      return book;
    }
    if (page.bookmarkTitle != 'Quick Guide' ||
        page.textBoxes.length != 2 ||
        page.textBoxes.first.text !=
            'Welcome to My Notes — 100% Free & Offline' ||
        page.textBoxes.last.text !=
            '• Stylus + Palm Rejection: Turn on Palm Rejection in the top bar so your palm rests comfortably while writing.\n'
                '• Hold-to-Snap Shapes: Pause briefly at the end of a line, circle, rectangle, or triangle to snap it cleanly.\n'
                '• Active Recall Tape: Cover key answers with Study Tape, then switch to Study Mode to tap and quiz yourself!' ||
        page.stickyNotes.length != 1 ||
        page.stickyNotes.single.text !=
            'Try Study Mode!\nTap the purple tape below to reveal the hidden term.' ||
        page.tapes.length != 1 ||
        page.strokes.isNotEmpty ||
        page.shapes.isNotEmpty ||
        page.images.isNotEmpty ||
        page.ocrText.isNotEmpty ||
        page.pdfBackgroundFile != null) {
      return book;
    }
    return book.copyWith(
      guideVersion: _guideVersion,
      pages: [_guidePage(page.id)],
    );
  }

  static const _guideInstructions =
      '• Turn Palm Reject off to draw with a finger. Leave it on to draw with a stylus and pan with a finger.\n'
      '• For Hold Snap, turn off Live Format. Draw a line or circle and hold the tip down for 1.2 seconds.\n'
      '• Turn on Study, then tap a tape strip to reveal or hide the answer.';

  NotePage _guidePage(String id) {
    return NotePage(
      id: id,
      width: PageSizePreset.a4Portrait.width,
      height: PageSizePreset.a4Portrait.height,
      template: PaperTemplate.cornell,
      paperColor: PaperColorPreset.cream,
      bookmarkTitle: 'Quick Guide',
      textBoxes: [
        TextElement(
          id: _uuid.v4(),
          x: 196,
          y: 36,
          width: 540,
          height: 52,
          text: 'Welcome to My Notes',
          fontSize: 22,
          bold: true,
          colorValue: 0xFF1E293B,
        ),
        TextElement(
          id: _uuid.v4(),
          x: 205,
          y: 120,
          width: 520,
          height: 220,
          text: _guideInstructions,
          fontSize: 16,
          colorValue: 0xFF334155,
        ),
        TextElement(
          id: _uuid.v4(),
          x: 208,
          y: 540,
          width: 235,
          height: 36,
          text: 'Hold Snap',
          fontSize: 16,
        ),
      ],
      stickyNotes: [
        StickyNoteElement(
          id: _uuid.v4(),
          x: 205,
          y: 360,
          width: 245,
          height: 155,
          color: StickyColor.yellow,
          text:
              'Which tool straightens a line?\nTurn on Study and tap the purple strip below.',
        ),
      ],
      tapes: [
        RecallTapeElement(
          id: _uuid.v4(),
          x: 205,
          y: 540,
          width: 250,
          height: 36,
          colorValue: 0xFF6366F1,
        ),
      ],
    );
  }

  Future<void> _seedStarterDataIfNeeded() => _serialize('seed', () async {
    if (customRootDir != null) return;
    final root = await getRootDir();
    final initMarker = File(
      '${root.path}${Platform.pathSeparator}$_initializedFile',
    );
    if (await initMarker.exists()) return;

    final notebooksDir = await getNotebooksDir();
    final existing = await notebooksDir.list().toList();
    if (existing.isNotEmpty ||
        (await (await _database).summaries()).isNotEmpty ||
        (await loadFolders()).isNotEmpty) {
      await initMarker.writeAsString('1', flush: true);
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final starterFolder = FolderItem(
      id: _uuid.v4(),
      name: 'Class Notes',
      colorValue: 0xFF4F46E5,
      createdAtMs: now,
    );
    await saveFolders([starterFolder]);

    final welcomePage = _guidePage(_uuid.v4());

    final welcomeNb = Notebook(
      id: _uuid.v4(),
      title: _guideTitle,
      guideVersion: _guideVersion,
      folderId: starterFolder.id,
      tags: ['guide', 'study'],
      isFavorite: true,
      cover: const NotebookCover(
        style: CoverStyle.striped,
        colorValue: 0xFF4F46E5,
        accentColorValue: 0xFF312E81,
      ),
      defaultTemplate: PaperTemplate.cornell,
      defaultPaperColor: PaperColorPreset.cream,
      pages: [welcomePage],
      flashcards: [
        Flashcard(
          id: _uuid.v4(),
          front: 'How do you snap a hand-drawn circle or straight line?',
          back:
              'Hold your stylus still for a moment at the end of the stroke (Hold-to-Snap).',
          pageIndex: 0,
        ),
        Flashcard(
          id: _uuid.v4(),
          front: 'How does Active Recall Tape work?',
          back:
              'Cover answers with Tape, enable Study Mode, and tap strips to hide/reveal.',
          pageIndex: 0,
        ),
      ],
      createdAtMs: now,
      updatedAtMs: now,
    );
    await saveNotebook(welcomeNb);
    await initMarker.writeAsString('1', flush: true);
  });
}
