import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:uuid/uuid.dart';

import '../models/study_models.dart';
import 'storage_service.dart';

class BackupImportResult {
  const BackupImportResult({
    required this.importedNotebooks,
    required this.importedFolders,
  });

  final int importedNotebooks;
  final int importedFolders;
}

class BackupService {
  BackupService(this._storage);

  final StorageService _storage;
  static const _uuid = Uuid();
  static const _maxArchiveBytes = 250 * 1024 * 1024;
  static const _maxEntryCount = 5000;
  static const _maxTotalExtractedBytes = 500 * 1024 * 1024;

  Future<File> exportNotebookZip(Notebook book, String path) =>
      _export(path, book);
  Future<File> exportFullLibraryZip(String path) => _export(path, null);

  Future<File> _export(String path, Notebook? single) async {
    final books = single == null ? await _storage.loadSummaries() : [single];
    if (single == null && _storage.recoveryWarnings.isNotEmpty) {
      throw StateError('Unreadable files require recovery.');
    }
    final temp = File('$path.${_uuid.v4()}.partial');
    ZipFileEncoder? writer;
    var size = 0, count = 0;
    void reserve(int n) {
      size += n;
      if (++count > _maxEntryCount || size > _maxTotalExtractedBytes) {
        throw const FormatException(
          'Backup too large. Export fewer notebooks.',
        );
      }
    }

    void add(String key, Object data) {
      final bytes = utf8.encode(jsonEncode(data));
      reserve(bytes.length);
      writer!.addArchiveFile(ArchiveFile(key, bytes.length, bytes));
    }

    try {
      writer = ZipFileEncoder()..create(temp.path);
      try {
        if (single == null) {
          add(
            'folders.json',
            (await _storage.loadFolders()).map((f) => f.toJson()).toList(),
          );
        }
        for (final item in books) {
          final loaded =
              item.summaryCount != null || item.pages.any((p) => p.deferred)
              ? await _storage.loadNotebook(item.id)
              : item;
          if (loaded == null) continue;
          final book = loaded;
          final prefix = single == null ? 'notebooks/${book.id}/' : '';
          add('${prefix}notebook.json', book.toJson());
          for (final name in _storage.assetNames(book)) {
            final file = await _storage.getAssetFile(book.id, name);
            reserve(await file.length());
            await writer.addFile(file, '${prefix}assets/$name', 0);
          }
        }
      } finally {
        await writer.close();
      }
      await _withZip(temp, (entries) async {
        if (entries.length != count) {
          throw const FormatException('Incomplete backup');
        }
        for (final f in entries.values) {
          _checked(f);
          f.clear();
        }
      });
      return await temp.rename(path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  List<int> _checked(ArchiveFile f) {
    final bytes = f.content;
    if (bytes.length != f.size ||
        (f.crc32 != null && getCrc32(bytes) != f.crc32)) {
      throw const FormatException('Damaged backup');
    }
    return bytes;
  }

  Future<T> _withZip<T>(
    File file,
    Future<T> Function(Map<String, ArchiveFile>) action,
  ) async {
    if (await file.length() > _maxArchiveBytes) {
      throw const FormatException(
        'Backup exceeds 250 MiB. Export smaller notebooks separately.',
      );
    }
    final input = InputFileStream(file.path);
    try {
      final archive = ZipDecoder().decodeStream(input);
      if (archive.files.length > _maxEntryCount) {
        throw const FormatException('Too many files');
      }
      var total = 0;
      final entries = <String, ArchiveFile>{};
      for (final f in archive.files) {
        total += f.size;
        if (f.size < 0 || total > _maxTotalExtractedBytes) {
          throw const FormatException('Backup too large');
        }
        if (!f.isFile) continue;
        if (f.isSymbolicLink || entries.containsKey(f.name)) {
          throw const FormatException('Invalid backup entry');
        }
        entries[f.name] = f;
      }
      return await action(entries);
    } finally {
      await input.close();
    }
  }

  // Fresh asset directories stay invisible until one database commit.
  Future<BackupImportResult> importBackupZip(String path) => _withZip(
    File(path),
    (entries) async {
      final created = <Directory>[];
      try {
        final single = entries.containsKey('notebook.json');
        final folderFile = entries['folders.json'];
        final records = entries.keys
            .where(
              (name) =>
                  name == 'notebook.json' ||
                  RegExp(r'^notebooks/[^/]+/notebook\.json$').hasMatch(name),
            )
            .toList();
        if ((records.isEmpty && folderFile == null) ||
            (single && records.length != 1)) {
          throw const FormatException('Unknown backup format');
        }
        dynamic parse(ArchiveFile f) => jsonDecode(utf8.decode(_checked(f)));
        final folders = <FolderItem>[];
        final ids = (await _storage.loadFolders()).map((f) => f.id).toSet();
        if (folderFile != null) {
          for (final raw in parse(folderFile) as List) {
            final folder = FolderItem.fromJson(raw as Map<String, dynamic>);
            if (ids.add(folder.id)) folders.add(folder);
          }
        }
        final books = <Notebook>[];
        final root = await _storage.getNotebooksDir();
        for (final key in records) {
          final original = _storage.validatedBook(
            parse(entries[key]!) as Map<String, dynamic>,
          );
          final prefix = key.substring(0, key.length - 'notebook.json'.length);
          if (!single && prefix != 'notebooks/${original.id}/') {
            throw const FormatException('Incorrect notebook ID');
          }
          final book = original.copyWith(
            id: _uuid.v4(),
            clearFolder: !ids.contains(original.folderId),
          );
          final dir = Directory('${root.path}/${book.id}');
          if (await dir.exists()) {
            throw StateError('Restore destination already exists');
          }
          created.add(dir);
          final assets = await _storage.getNotebookAssetsDir(book.id);
          for (final name in _storage.assetNames(book)) {
            final entry = entries['${prefix}assets/$name'];
            if (entry == null) throw FormatException('Missing asset: $name');
            await File(
              '${assets.path}/$name',
            ).writeAsBytes(_checked(entry), flush: true);
            entry.clear();
          }
          books.add(book);
        }
        await _storage.restoreBooks(books, folders);
        return BackupImportResult(
          importedNotebooks: books.length,
          importedFolders: folders.length,
        );
      } catch (_) {
        for (final dir in created) {
          if (await dir.exists()) await dir.delete(recursive: true);
        }
        rethrow;
      }
    },
  );
}
