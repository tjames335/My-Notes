import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import '../models/note_page.dart';
import '../models/study_models.dart';

typedef Json = Map<String, dynamic>;

Uint8List _pack(NotePage page) =>
    Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(page.toJson()))));
NotePage _unpack(Uint8List bytes) =>
    NotePage.fromJson(jsonDecode(utf8.decode(gzip.decode(bytes))) as Json);

Future<List<Uint8List>> _encode(List<NotePage> pages) =>
    Isolate.run(() => pages.map(_pack).toList());
Future<List<NotePage>> _decode(List<Uint8List> data) =>
    Isolate.run(() => data.map(_unpack).toList());

/// Handwritten SQL keeps the FTS and compressed page tables in one transaction.
class NotesDatabase extends GeneratedDatabase {
  NotesDatabase(File file)
    : super(
        NativeDatabase.createInBackground(
          file,
          setup: (db) {
            db.execute('PRAGMA busy_timeout=5000');
            db.execute('PRAGMA journal_mode=WAL');
            db.execute('PRAGMA foreign_keys=ON');
            db.execute('PRAGMA synchronous=FULL');
          },
        ),
      );

  @override
  int get schemaVersion => 1;
  @override
  Iterable<TableInfo> get allTables => const [];
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      for (final sql in [
        'CREATE TABLE books(pk INTEGER PRIMARY KEY,id TEXT UNIQUE NOT NULL, updated INTEGER NOT NULL, metadata TEXT NOT NULL, count INTEGER NOT NULL CHECK(count>0))',
        'CREATE INDEX recent ON books(updated DESC)',
        'CREATE TABLE folders(id TEXT PRIMARY KEY, data TEXT NOT NULL)',
        'CREATE TABLE migrated(source TEXT PRIMARY KEY)',
        '''CREATE TABLE pages(pk INTEGER PRIMARY KEY,book TEXT REFERENCES books(id) ON DELETE CASCADE,
        id TEXT NOT NULL, pos INTEGER NOT NULL, width REAL, height REAL, pdf TEXT,
        content BLOB NOT NULL, UNIQUE(book,id))''',
        'CREATE INDEX ordered ON pages(book,pos)',
        '''CREATE VIRTUAL TABLE search USING fts5(book UNINDEXED, page UNINDEXED, body, tokenize="trigram case_sensitive 1")''',
        '''CREATE TRIGGER remove_book_search AFTER DELETE ON books BEGIN
        DELETE FROM search WHERE rowid=-old.pk; END''',
        '''CREATE TRIGGER remove_search AFTER DELETE ON pages BEGIN
        DELETE FROM search WHERE rowid=old.rowid; END''',
      ]) {
        await customStatement(sql);
      }
    },
    beforeOpen: (details) async {
      if (details.versionNow != schemaVersion) {
        throw StateError('Unsupported database');
      }
    },
    onUpgrade: (_, from, to) async =>
        throw StateError('Unsupported database version $from'),
  );

  Future<List<QueryRow>> rows(String sql, [List<String> args = const []]) =>
      customSelect(
        sql,
        variables: args.map(Variable.withString).toList(),
      ).get();

  // Existing pages were indexed with a newline between every Auto box.
  // Reindex possible multi-box pages once, in bounded batches, on demand.
  Future<void>? _phraseIndex;
  Future<void> _upgradePhraseIndex() async {
    const marker = 'auto-phrases-v1';
    if ((await rows('SELECT source FROM migrated WHERE source=?', [marker])).isNotEmpty) {
      return;
    }
    var last = 0;
    while (true) {
      final batch = await customSelect('''
        SELECT p.pk,p.content,s.body FROM pages p JOIN search s ON s.rowid=p.pk
        WHERE p.pk>? AND instr(rtrim(s.body,char(10)),char(10))>0
        ORDER BY p.pk LIMIT 16''', variables: [Variable.withInt(last)]).get();
      if (batch.isEmpty) break;
      last = batch.last.read<int>('pk');
      final decoded = await _decode([
        for (final r in batch) r.read<Uint8List>('content'),
      ]);
      for (final (i, page) in decoded.indexed) {
        if (page.textBoxes.where((box) => box.isConvertedText).length < 2) continue;
        final body = page.searchableText.toLowerCase();
        if (body == batch[i].read<String>('body')) continue;
        // Never overwrite an edit committed during background decoding.
        await customStatement('''UPDATE search SET body=? WHERE rowid=? AND
          EXISTS (SELECT 1 FROM pages WHERE pk=? AND content=?)''', [
          body, batch[i].read<int>('pk'), batch[i].read<int>('pk'),
          batch[i].read<Uint8List>('content'),
        ]);
      }
    }
    await customStatement('INSERT OR IGNORE INTO migrated(source) VALUES(?)', [marker]);
  }

  Future<Set<String>> matching(String q) async {
    if (q.contains(' ')) {
      try {
        await (_phraseIndex ??= _upgradePhraseIndex());
      } catch (_) {
        _phraseIndex = null;
        // Keep the existing index usable if an older page cannot be decoded.
      }
    }
    final useFts = q.runes.length >= 3 && !q.contains('\x00');
    final hits = await rows(
      useFts
          ? 'SELECT DISTINCT book FROM search WHERE search MATCH ?'
          : 'SELECT DISTINCT book FROM search WHERE instr(body,?)>0',
      [useFts ? '"${q.replaceAll('"', '""')}"' : q],
    );
    return hits.map((r) => r.read<String>('book')).toSet();
  }

  // Optional learning data is initialized independently of notebook migration.
  // The singleton row is also the commit marker for the legacy JSON import.
  Future<({Json shapes, bool hasWords})> openCaseMemory(
    Future<Json> Function() readLegacy,
  ) async {
    await customStatement('''CREATE TABLE IF NOT EXISTS case_words(
      digest TEXT PRIMARY KEY, pattern TEXT NOT NULL) WITHOUT ROWID''');
    await customStatement('''CREATE TABLE IF NOT EXISTS case_profile(
      id INTEGER PRIMARY KEY CHECK(id=1), shapes TEXT NOT NULL)''');
    const select = 'SELECT shapes FROM case_profile WHERE id=1';
    var state = await rows(select);
    if (state.isEmpty) {
      final legacy = await readLegacy();
      final patterns = legacy.remove('words') as Map<String, String>?;
      await transaction(() async {
        await customStatement(
          'INSERT OR IGNORE INTO case_profile(id,shapes) VALUES(1,?)',
          [jsonEncode(legacy)],
        );
        if (patterns != null &&
            (await rows('SELECT changes() AS n')).single.read<int>('n') == 1) {
          await _putPatterns(patterns);
        }
      });
      state = await rows(select);
    }
    return (
      shapes: jsonDecode(state.single.read<String>('shapes')) as Json,
      hasWords: (await rows('SELECT 1 FROM case_words LIMIT 1')).isNotEmpty,
    );
  }

  Future<Map<String, String>> casePatterns(List<String> keys) async {
    final found = <String, String>{};
    for (var i = 0; i < keys.length; i += 400) {
      final chunk = keys.sublist(i, i + 400 > keys.length ? keys.length : i + 400);
      final marks = List.filled(chunk.length, '?').join(',');
      for (final row in await rows(
        'SELECT digest,pattern FROM case_words WHERE digest IN ($marks)',
        chunk,
      )) {
        found[row.read<String>('digest')] = row.read<String>('pattern');
      }
    }
    return found;
  }

  Future<void> _putPatterns(Map<String, String?> changes) async {
    await batch((batch) {
      for (final entry in changes.entries) {
        if (entry.value == null) {
          batch.customStatement('DELETE FROM case_words WHERE digest=?', [entry.key]);
        } else {
          batch.customStatement(
            'INSERT OR REPLACE INTO case_words(digest,pattern) VALUES(?,?)',
            [entry.key, entry.value],
          );
        }
      }
    });
  }

  Future<void> saveCaseMemory(Json? shapes, Map<String, String?> changes,
      {bool reset = false}) => transaction(() async {
    if (reset) await customStatement('DELETE FROM case_words');
    if (changes.isNotEmpty) await _putPatterns(changes);
    if (shapes != null) {
      await customStatement('UPDATE case_profile SET shapes=? WHERE id=1', [jsonEncode(shapes)]);
    }
  });

  Future<List<FolderItem>> folders() async => [
    for (final row in await rows('SELECT data FROM folders ORDER BY rowid'))
      FolderItem.fromJson(jsonDecode(row.read<String>('data')) as Json),
  ];
  Future<void> putFolders(List<FolderItem> items) => transaction(() async {
    await customStatement('DELETE FROM folders');
    for (final f in items) {
      await customStatement('INSERT INTO folders VALUES(?,?)', [
        f.id,
        jsonEncode(f.toJson()),
      ]);
    }
  });

  Notebook _metadata(QueryRow r) =>
      Notebook.fromJson(jsonDecode(r.read<String>('metadata')) as Json);
  Future<List<Notebook>> summaries() async => [
    for (final row in await rows(
      'SELECT metadata,count FROM books ORDER BY updated DESC',
    ))
      _metadata(row).copyWith(summaryCount: row.read<int>('count')),
  ];

  // Only the latest committed version may skip encoding. Weak references
  // allow pages outside the editor/undo window to be reclaimed.
  final _saved = <String, Map<String, WeakReference<NotePage>>>{};
  void forget(String id) => _saved.remove(id);
  void remember(String id, Iterable<NotePage> pages) {
    final cache = _saved.putIfAbsent(id, () => {});
    for (final p in pages) {
      if (!p.deferred) cache[p.id] = WeakReference(p);
    }
  }

  Future<List<NotePage>> fetch(String id, List<String> ids) async {
    final result = <NotePage>[];
    for (var start = 0; start < ids.length; start += 100) {
      final chunk = ids.skip(start).take(100).toList();
      final marks = List.filled(chunk.length, '?').join(',');
      final values = await rows(
        'SELECT content FROM pages WHERE book=? AND id IN ($marks)',
        [id, ...chunk],
      );
      final decoded = await _decode([
        for (final r in values) r.read<Uint8List>('content'),
      ]);
      final byId = {for (final p in decoded) p.id: p};
      for (final key in chunk) {
        final page = byId[key];
        if (page == null) throw const FormatException('Missing page data');
        result.add(page);
      }
    }
    return result;
  }

  Future<Notebook?> readBook(String id, {bool lazy = false}) async {
    final info = await rows('SELECT metadata,count FROM books WHERE id=?', [
      id,
    ]);
    if (info.isEmpty) return null;
    final book = _metadata(info.single);
    final headers = await rows(
      'SELECT id,width,height,pdf FROM pages WHERE book=? ORDER BY pos',
      [id],
    );
    if (book.id != id ||
        headers.length != info.single.read<int>('count') ||
        headers.isEmpty) {
      throw const FormatException('Incomplete notebook');
    }
    final center = book.lastOpenedPage.clamp(0, headers.length - 1);
    final pages = [
      for (final h in headers)
        NotePage(
          id: h.read<String>('id'),
          width: h.read<double>('width'),
          height: h.read<double>('height'),
          pdfBackgroundFile: h.readNullable<String>('pdf'),
          deferred: true,
        ),
    ];
    final start = lazy ? (center - 2).clamp(0, pages.length) : 0;
    final end = lazy ? (center + 4).clamp(0, pages.length) : pages.length;
    pages.setRange(
      start,
      end,
      await fetch(id, [for (final p in pages.sublist(start, end)) p.id]),
    );
    return book.copyWith(pages: pages);
  }

  Future<void> put(Notebook book, {bool insertOnly = false}) async {
    final id = book.id;
    final header = book.copyWith(pages: const []);
    final meta = jsonEncode(header.toJson());
    Future<void> indexHeader() async {
      final text = header.fullSearchText;
      final old = await rows(
        'SELECT body FROM search WHERE rowid=-(SELECT pk FROM books WHERE id=?)',
        [id],
      );
      if (old.isNotEmpty && old.single.read<String>('body') == text) return;
      await customStatement(
        "INSERT OR REPLACE INTO search(rowid,book,page,body) SELECT -pk,id,'',? FROM books WHERE id=?",
        [text, id],
      );
    }

    if (book.summaryCount != null) {
      final n = await customUpdate(
        'UPDATE books SET metadata=?,updated=? WHERE id=?',
        variables: [
          Variable.withString(meta),
          Variable.withInt(book.updatedAtMs),
          Variable.withString(id),
        ],
      );
      if (n != 1) throw StateError('Notebook no longer exists');
      await indexHeader();
      return;
    }
    final pages = book.pages;
    if (pages.isEmpty ||
        pages.any((p) => p.id.isEmpty) ||
        pages.map((p) => p.id).toSet().length != pages.length) {
      throw const FormatException('Missing or duplicate pages');
    }
    final old = {
      for (final r in await rows('SELECT id,pos FROM pages WHERE book=?', [id]))
        r.read<String>('id'): r.read<int>('pos'),
    };
    final changed = <NotePage>[];
    for (final p in pages) {
      if (p.deferred) {
        if (!old.containsKey(p.id)) {
          throw StateError('Cannot save a missing page');
        }
      } else if (!old.containsKey(p.id) ||
          !identical(p, _saved[id]?[p.id]?.target)) {
        changed.add(p);
      }
    }
    await customStatement(
      'INSERT INTO books(id,updated,metadata,count) VALUES(?,?,?,?) ${insertOnly ? "" : "ON CONFLICT(id) DO UPDATE SET updated=excluded.updated,metadata=excluded.metadata,count=excluded.count"}',
      [id, book.updatedAtMs, meta, pages.length],
    );
    await indexHeader();
    for (final (i, p) in pages.indexed) {
      final previous = old.remove(p.id);
      if (previous != null && previous != i) {
        await customStatement('UPDATE pages SET pos=? WHERE book=? AND id=?', [
          i,
          id,
          p.id,
        ]);
      }
    }
    for (final key in old.keys) {
      await customStatement('DELETE FROM pages WHERE book=? AND id=?', [
        id,
        key,
      ]);
    }
    final positions = {for (final (i, p) in pages.indexed) p.id: i};
    for (var start = 0; start < changed.length; start += 32) {
      final chunk = changed.skip(start).take(32).toList();
      final encoded = await _encode(chunk);
      for (final (i, p) in chunk.indexed) {
        await customStatement(
          '''INSERT INTO pages(book,id,pos,width,height,pdf,content) VALUES(?,?,?,?,?,?,?)
          ON CONFLICT(book,id) DO UPDATE SET width=excluded.width,height=excluded.height,
          pdf=excluded.pdf,content=excluded.content''',
          [
            id,
            p.id,
            positions[p.id],
            p.width,
            p.height,
            p.pdfBackgroundFile,
            encoded[i],
          ],
        );
        await customStatement(
          'DELETE FROM search WHERE rowid=(SELECT rowid FROM pages WHERE book=? AND id=?)',
          [id, p.id],
        );
        await customStatement(
          'INSERT INTO search(rowid,book,page,body) SELECT rowid,book,id,? FROM pages WHERE book=? AND id=?',
          [p.searchableText.toLowerCase(), id, p.id],
        );
      }
    }
  }
}
