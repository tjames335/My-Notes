import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../models/app_settings.dart';
import '../models/enums.dart';
import '../models/study_models.dart';
import '../services/backup_service.dart';
import '../services/ocr_service.dart';
import '../services/pdf_service.dart';
import '../services/storage_service.dart';
import '../utils/library_names.dart';
import '../widgets/library_name_field.dart';
import '../widgets/notebook_cover_widget.dart';
import 'editor_screen.dart';

enum _LibraryFilter { all, favorites, pdfs, trash, folder }

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.storage,
    required this.settings,
    required this.onSettingsChanged,
  });

  final StorageService storage;
  final AppSettings settings;
  final ValueChanged<AppSettings> onSettingsChanged;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  static const _uuid = Uuid();

  late final PdfService _pdfService;
  late final BackupService _backupService;
  late final OcrService _ocrService;

  List<Notebook> _notebooks = [];
  List<FolderItem> _folders = [];
  bool _loading = true;

  _LibraryFilter _filter = _LibraryFilter.all;
  String? _selectedFolderId;
  String? _selectedTag;
  String _searchQuery = '';
  bool _isGridView = true;

  static const _coverColors = [
    (0xFF4F46E5, 0xFF312E81),
    (0xFF2563EB, 0xFF1E40AF),
    (0xFF059669, 0xFF065F46),
    (0xFFDC2626, 0xFF991B1B),
    (0xFFD97706, 0xFF92400E),
    (0xFF7C3AED, 0xFF5B21B6),
    (0xFF0F172A, 0xFF334155),
    (0xFFEC4899, 0xFF9D174D),
  ];

  @override
  void initState() {
    super.initState();
    _pdfService = PdfService(widget.storage);
    _backupService = BackupService(widget.storage);
    _ocrService = OcrService(widget.storage);
    unawaited(_ocrService.prepareCaseProfile());
    _reloadLibrary();
  }

  Set<String> _matches = {};
  int _searchNumber = 0;
  String? _loadError;
  Future<void> _search(String value) async {
    final seq = ++_searchNumber;
    final q = value.trim().toLowerCase();
    setState(() {
      _searchQuery = value;
      _matches = {};
    });
    if (q.isEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (!mounted || seq != _searchNumber) return;
    try {
      final hits = await widget.storage.searchPages(q);
      if (mounted && seq == _searchNumber) setState(() => _matches = hits);
    } catch (_) {
      if (mounted) _message('Could not search page text.');
    }
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  int _loadNumber = 0;
  Future<void> _reloadLibrary() async {
    final number = ++_loadNumber;
    try {
      final notebooks = await widget.storage.loadSummaries();
      final folders = await widget.storage.loadFolders();
      if (!mounted || number != _loadNumber) return;
      setState(() {
        _loadError = null;
        _folders = folders;
        _notebooks = notebooks;
        if (!_allTags.contains(_selectedTag)) _selectedTag = null;
        _loading = false;
      });
      if (_searchQuery.isNotEmpty) _search(_searchQuery);
    } catch (_) {
      if (mounted && number == _loadNumber) {
        setState(() {
          _loading = false;
          _loadError =
              'Could not open the library. Check free space and retry. Original files have been retained.';
        });
      }
    }
  }

  List<Notebook> get _filteredNotebooks {
    Iterable<Notebook> list = _notebooks;
    switch (_filter) {
      case _LibraryFilter.all:
        list = list.where((n) => !n.isTrashed);
        break;
      case _LibraryFilter.favorites:
        list = list.where((n) => !n.isTrashed && n.isFavorite);
        break;
      case _LibraryFilter.pdfs:
        list = list.where((n) => !n.isTrashed && n.isPdfNotebook);
        break;
      case _LibraryFilter.trash:
        list = list.where((n) => n.isTrashed);
        break;
      case _LibraryFilter.folder:
        list = list.where(
          (n) => !n.isTrashed && n.folderId == _selectedFolderId,
        );
        break;
    }

    if (_filter != _LibraryFilter.trash && _selectedTag != null) {
      list = list.where((n) => n.tags.contains(_selectedTag));
    }

    final q = _searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list.where(
        (n) => _matches.contains(n.id) || n.title.toLowerCase().contains(q),
      );
    }

    final sorted = list.toList();
    switch (widget.settings.sortBy) {
      case NotebookSortBy.updatedDesc:
        sorted.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
        break;
      case NotebookSortBy.createdDesc:
        sorted.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
        break;
      case NotebookSortBy.titleAsc:
        sorted.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
        break;
    }
    return sorted;
  }

  Set<String> get _allTags {
    final set = <String>{};
    for (final nb in _notebooks) {
      if (!nb.isTrashed) set.addAll(nb.tags);
    }
    return set;
  }

  String _folderNameOf(String? id) {
    if (id == null) return '';
    for (final f in _folders) {
      if (f.id == id) return f.name;
    }
    return '';
  }

  bool _openingEditor = false;

  Future<void> _openNotebook(Notebook nb, {Notebook? splitWith}) async {
    // Hold the guard across both the load and the lifetime of the route.
    // A second editor could otherwise save an older snapshot on close.
    if (!mounted || _openingEditor) return;
    _openingEditor = true;
    try {
      await _showNotebook(nb, splitWith: splitWith);
    } finally {
      _openingEditor = false;
    }
  }

  Future<void> _showNotebook(Notebook nb, {Notebook? splitWith}) async {
    if (nb.isTrashed) {
      final restore = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Restore notebook?'),
          content: Text('Move "${nb.title}" from Trash back to your library?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Restore'),
            ),
          ],
        ),
      );
      if (mounted && restore == true) await _handleNotebookMenu(nb, 'restore');
      return;
    }
    if (!mounted) return;
    Notebook? loaded;
    try {
      loaded = await widget.storage.loadNotebook(nb.id, lazy: true);
      if (splitWith != null) {
        splitWith = await widget.storage.loadNotebook(splitWith.id);
      }
    } catch (_) {
      _message('Could not read the notebook. The stored data was retained.');
      return;
    }
    if (loaded == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open this notebook.')),
        );
      }
      return;
    }
    if (!mounted) return;
    final opened = loaded;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EditorScreen(
          notebook: opened,
          allNotebooks: _notebooks,
          settings: widget.settings,
          storage: widget.storage,
          pdfService: _pdfService,
          ocrService: _ocrService,
          initialSplitNotebook: splitWith,
          onSettingsChanged: widget.onSettingsChanged,
        ),
      ),
    );
    await _reloadLibrary();
  }

  Future<void> _quickNote() async {
    final nb = await widget.storage.createNotebook(
      title: 'Quick Note ${DateTime.now().month}/${DateTime.now().day}',
      folderId: _filter == _LibraryFilter.folder ? _selectedFolderId : null,
      template: PaperTemplate.ruled,
      paperColor: PaperColorPreset.white,
    );
    await _reloadLibrary();
    await _openNotebook(nb);
  }

  Widget _folderPicker(String? folderId, ValueChanged<String?> onChanged) {
    return DropdownButtonFormField<String?>(
      initialValue: _folders.any((f) => f.id == folderId) ? folderId : null,
      isExpanded: true,
      icon: const Padding(
        padding: EdgeInsets.only(left: 12),
        child: Icon(Icons.arrow_drop_down),
      ),
      decoration: const InputDecoration(
        labelText: 'Folder',
        border: OutlineInputBorder(),
      ),
      items: [
        const DropdownMenuItem<String?>(value: null, child: Text('No Folder')),
        for (final folder in _folders)
          DropdownMenuItem<String?>(
            value: folder.id,
            child: Text(
              folder.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: onChanged,
    );
  }

  Future<void> _showCreateNotebookDialog() async {
    var titleInput = '';
    var tagInput = '';
    String? folderId = _filter == _LibraryFilter.folder
        ? _selectedFolderId
        : null;
    var template = PaperTemplate.ruled;
    var paperColor = PaperColorPreset.white;
    var sizePreset = PageSizePreset.a4Portrait;
    var coverStyle = CoverStyle.striped;
    var coverPair = _coverColors.first;

    String? suggestion() =>
        notebookSuggestion(_notebooks, titleInput, folderId);
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 16,
          ),
          title: const Text('New Notebook'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Notebook Title',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  LibraryNameField(
                    initialValue: titleInput,
                    onChanged: (v) => setS(() => titleInput = v),
                    suggestion: suggestion(),
                    next: true,
                    hint: 'e.g., Chemistry notes',
                  ),
                  const SizedBox(height: 18),
                  _folderPicker(folderId, (v) => setS(() => folderId = v)),
                  const SizedBox(height: 18),
                  TextFormField(
                    initialValue: tagInput,
                    onChanged: (v) => tagInput = v,
                    decoration: const InputDecoration(
                      labelText: 'Tags',
                      hintText: 'math, exam, unit1',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Cover Style & Color',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    children: CoverStyle.values.map((s) {
                      return ChoiceChip(
                        label: Text(s.label),
                        selected: coverStyle == s,
                        onSelected: (_) => setS(() => coverStyle = s),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: _coverColors.map((pair) {
                      final selected = coverPair == pair;
                      return GestureDetector(
                        onTap: () => setS(() => coverPair = pair),
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: Color(pair.$1),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: selected ? Colors.black : Colors.black26,
                              width: selected ? 3 : 1,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Paper Size',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: PageSizePreset.values.map((sz) {
                      return ChoiceChip(
                        label: Text(sz.label),
                        selected: sizePreset == sz,
                        onSelected: (_) => setS(() => sizePreset = sz),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Paper Template',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: PaperTemplate.values.map((t) {
                      return ChoiceChip(
                        label: Text(t.label),
                        selected: template == t,
                        onSelected: (_) => setS(() => template = t),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Paper Color',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: PaperColorPreset.values.map((c) {
                      return ChoiceChip(
                        avatar: CircleAvatar(backgroundColor: c.background),
                        label: Text(c.label),
                        selected: paperColor == c,
                        onSelected: (_) => setS(() => paperColor = c),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: suggestion() == null
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: const Text('Create & Open'),
            ),
          ],
        ),
      ),
    );

    if (created == true) {
      final tags = tagInput
          .split(',')
          .map((e) => e.trim().replaceAll('#', ''))
          .where((e) => e.isNotEmpty)
          .toList();
      final nb = await widget.storage.createNotebook(
        title: notebookTitle(titleInput),
        folderId: folderId,
        tags: tags,
        template: template,
        paperColor: paperColor,
        sizePreset: sizePreset,
        cover: NotebookCover(
          style: coverStyle,
          colorValue: coverPair.$1,
          accentColorValue: coverPair.$2,
        ),
      );
      await _reloadLibrary();
      await _openNotebook(nb);
    }
  }

  bool _backupBusy = false;
  Future<void> _backupAction(String action) async {
    if (_backupBusy) return;
    setState(() => _backupBusy = true);
    try {
      if (action == 'restore') {
        final file = await FilePicker.pickFile(
          dialogTitle: 'Restore a My Notes backup',
          type: FileType.custom,
          allowedExtensions: const ['zip'],
        );
        if (file?.path == null || !mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Restore backup?'),
            content: const Text(
              'Adds notebooks as separate copies. Existing notes will be kept.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Restore'),
              ),
            ],
          ),
        );
        if (ok != true || !mounted) return;
        final result = await _backupService.importBackupZip(file!.path!);
        await _reloadLibrary();
        _message(
          'Restored ${result.importedNotebooks} notebooks and ${result.importedFolders} folders.',
        );
      } else {
        final dir = await getTemporaryDirectory();
        final file = await _backupService.exportFullLibraryZip(
          '${dir.path}/My-Notes-${DateTime.now().millisecondsSinceEpoch}.zip',
        );
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path)],
            text: 'My Notes library backup',
          ),
        );
      }
    } on FormatException catch (e) {
      _message(e.message);
    } catch (_) {
      _message(
        'Backup operation failed. Check the archive, recovery warnings and free space.',
      );
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _importPdf() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Select a PDF to Annotate',
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    if (picked == null || picked.path == null) return;
    if (!mounted) return;

    int renderedCount = 0;
    StateSetter? dialogSetState;
    bool showing = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) {
          dialogSetState = setS;
          return PopScope(
            canPop: false,
            child: AlertDialog(
              title: const Text('Importing PDF...'),
              content: Row(
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      renderedCount == 0
                          ? 'Preparing pages from ${picked.name}...'
                          : 'Rendered page $renderedCount...',
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    try {
      final nb = await _pdfService.importPdfAsNotebook(
        pdfFile: File(picked.path!),
        title: picked.name.replaceAll(
          RegExp(r'\.pdf$', caseSensitive: false),
          '',
        ),
        folderId: _filter == _LibraryFilter.folder ? _selectedFolderId : null,
        onPageRendered: (count) {
          renderedCount = count;
          if (mounted && showing) dialogSetState?.call(() {});
        },
      );
      if (!mounted) return;
      showing = false;
      Navigator.pop(context);
      await _reloadLibrary();
      await _openNotebook(nb);
    } catch (e) {
      if (mounted) {
        if (showing) {
          showing = false;
          Navigator.pop(context);
        }
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to import PDF: $e')));
      }
    }
  }

  Future<void> _createOrEditFolder({FolderItem? existing}) async {
    var name = existing?.name ?? '';
    String? suggestion() =>
        folderSuggestion(_folders, name, existing: existing);
    var colorVal = existing?.colorValue ?? _coverColors.first.$1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(existing == null ? 'New Folder' : 'Rename Folder'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LibraryNameField(
                initialValue: name,
                label: 'Folder Name',
                onChanged: (v) => setS(() => name = v),
                suggestion: suggestion(),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: _coverColors.map((pair) {
                  return GestureDetector(
                    onTap: () => setS(() => colorVal = pair.$1),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: Color(pair.$1),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: colorVal == pair.$1
                              ? Colors.black
                              : Colors.black26,
                          width: colorVal == pair.$1 ? 3 : 1,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: name.trim().isNotEmpty && suggestion() == null
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && name.trim().isNotEmpty) {
      final list = List<FolderItem>.from(_folders);
      if (existing == null) {
        list.add(
          FolderItem(
            id: _uuid.v4(),
            name: name.trim(),
            colorValue: colorVal,
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      } else {
        final idx = list.indexWhere((f) => f.id == existing.id);
        if (idx >= 0) {
          list[idx] = existing.copyWith(
            name: name.trim(),
            colorValue: colorVal,
          );
        }
      }
      await widget.storage.saveFolders(list);
      await _reloadLibrary();
    }
  }

  Future<void> _deleteFolder(FolderItem folder) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete Folder "${folder.name}"?'),
        content: const Text(
          'Notebooks inside this folder will be moved to All Notes (not deleted).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Folder'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      try {
        for (final nb in _notebooks.where((n) => n.folderId == folder.id)) {
          final moved = nb.copyWith(clearFolder: true);
          if (nb.isTrashed) {
            await widget.storage.saveNotebook(moved);
          } else {
            await widget.storage.saveWithAvailableTitle(moved);
          }
        }
        final nextFolders = _folders.where((f) => f.id != folder.id).toList();
        await widget.storage.saveFolders(nextFolders);
        if (!mounted) return;
        if (_selectedFolderId == folder.id) {
          setState(() {
            _filter = _LibraryFilter.all;
            _selectedFolderId = null;
          });
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to delete folder: $e')),
          );
        }
      } finally {
        if (mounted) await _reloadLibrary();
      }
    }
  }

  Future<void> _deletePermanently(List<Notebook> books) async {
    if (books.isEmpty) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete permanently?'),
        content: Text(
          books.length == 1
              ? 'Delete “${books.single.title}” and all its files? This cannot be undone.'
              : 'Delete ${books.length} notebooks and their files? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete forever'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    try {
      for (final book in books) {
        final current = await widget.storage.loadNotebook(book.id);
        if (current?.isTrashed == true) {
          await widget.storage.permanentlyDeleteNotebook(book.id);
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Some notebooks could not be deleted.')),
        );
      }
    }
    if (mounted) await _reloadLibrary();
  }

  Future<void> _handleNotebookMenu(Notebook nb, String action) async {
    try {
      await _performNotebookAction(nb, action);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Notebook operation failed. Check the files and free space.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _performNotebookAction(Notebook nb, String action) async {
    if (['export_pdf', 'export_zip', 'duplicate'].contains(action)) {
      final loaded = await widget.storage.loadNotebook(nb.id);
      if (loaded == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not open this notebook.')),
          );
        }
        return;
      }
      nb = loaded;
    }
    if (!mounted) return;
    switch (action) {
      case 'open':
        await _openNotebook(nb);
        break;
      case 'split':
        final others = _notebooks
            .where((n) => !n.isTrashed && n.id != nb.id)
            .toList();
        if (others.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Create or import a second notebook to use Split View.',
              ),
            ),
          );
          return;
        }
        final second = await showDialog<Notebook>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: Text('Open "${nb.title}" alongside:'),
            children: others.map((o) {
              return SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, o),
                child: ListTile(
                  leading: Icon(
                    o.isPdfNotebook
                        ? Icons.picture_as_pdf_rounded
                        : Icons.menu_book_rounded,
                  ),
                  title: Text(o.title),
                ),
              );
            }).toList(),
          ),
        );
        if (second != null) {
          await _openNotebook(nb, splitWith: second);
        }
        break;
      case 'edit':
        await _editNotebookDetails(nb);
        break;
      case 'duplicate':
        await widget.storage.duplicateNotebook(nb);
        await _reloadLibrary();
        break;
      case 'export_pdf':
        final bytes = await _pdfService.exportNotebookToPdfBytes(nb);
        await Printing.sharePdf(
          bytes: bytes,
          filename: '${nb.title.replaceAll(RegExp(r'[^\w\s-]+'), '_')}.pdf',
        );
        break;
      case 'export_zip':
        final tempDir = await getTemporaryDirectory();
        final outPath =
            '${tempDir.path}${Platform.pathSeparator}${nb.title.replaceAll(RegExp(r'[^\w\s-]+'), '_')}.zip';
        await _backupService.exportNotebookZip(nb, outPath);
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(outPath)],
            text: 'My Notes backup: ${nb.title}',
          ),
        );
        break;
      case 'trash':
        await widget.storage.saveNotebook(
          nb.copyWith(
            isTrashed: true,
            trashedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        await _reloadLibrary();
        break;
      case 'restore':
        await widget.storage.saveWithAvailableTitle(
          nb.copyWith(isTrashed: false, clearTrashedAt: true),
        );
        await _reloadLibrary();
        break;
      case 'delete_forever':
        await _deletePermanently([nb]);
        break;
    }
  }

  Future<void> _editNotebookDetails(Notebook nb) async {
    var titleInput = nb.title;
    var tagInput = nb.tags.join(', ');
    String? folderId = nb.folderId;
    String? suggestion() =>
        notebookSuggestion(_notebooks, titleInput, folderId, existing: nb);
    var coverStyle = nb.cover.style;
    var colorVal = nb.cover.colorValue;
    var accentVal = nb.cover.accentColorValue;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 16,
          ),
          title: const Text('Notebook Details'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LibraryNameField(
                    initialValue: titleInput,
                    onChanged: (v) => setS(() => titleInput = v),
                    suggestion: suggestion(),
                    label: 'Title',
                    autofocus: false,
                  ),
                  const SizedBox(height: 12),
                  _folderPicker(folderId, (v) => setS(() => folderId = v)),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: tagInput,
                    onChanged: (v) => tagInput = v,
                    decoration: const InputDecoration(
                      labelText: 'Tags (comma separated)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    children: CoverStyle.values.map((s) {
                      return ChoiceChip(
                        label: Text(s.label),
                        selected: coverStyle == s,
                        onSelected: (_) => setS(() => coverStyle = s),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: _coverColors.map((pair) {
                      return GestureDetector(
                        onTap: () => setS(() {
                          colorVal = pair.$1;
                          accentVal = pair.$2;
                        }),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Color(pair.$1),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: colorVal == pair.$1
                                  ? Colors.black
                                  : Colors.black26,
                              width: colorVal == pair.$1 ? 3 : 1,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: suggestion() == null
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      final tags = tagInput
          .split(',')
          .map((e) => e.trim().replaceAll('#', ''))
          .where((e) => e.isNotEmpty)
          .toList();
      await widget.storage.saveNotebook(
        nb.copyWith(
          title: notebookTitle(titleInput, nb),
          folderId: folderId,
          clearFolder: folderId == null,
          tags: tags,
          cover: nb.cover.copyWith(
            style: coverStyle,
            colorValue: colorVal,
            accentColorValue: accentVal,
          ),
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await _reloadLibrary();
    }
  }

  Future<void> _openSettingsDialog() async {
    var settings = widget.settings;
    var endpoint = settings.aiEndpoint;
    var apiKey = settings.aiApiKey;
    final providerKey = TextEditingController(text: apiKey);
    var modelName = settings.aiModel;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 16,
          ),
          title: const Text('Settings'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Smart Ink Protection'),
                    subtitle: const Text(
                      'Keep uncertain writing, likely formulas and drawings as ink in all three modes.',
                    ),
                    value: settings.smartInkProtection,
                    onChanged: (v) {
                      setS(
                        () =>
                            settings = settings.copyWith(smartInkProtection: v),
                      );
                      widget.onSettingsChanged(settings);
                    },
                  ),
                  const Text(
                    'App Theme',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<ThemeMode>(
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.system,
                        label: Text('System'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.light,
                        label: Text('Light'),
                      ),
                      ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                    ],
                    selected: {settings.themeMode},
                    onSelectionChanged: (v) {
                      setS(
                        () => settings = settings.copyWith(themeMode: v.first),
                      );
                      widget.onSettingsChanged(settings);
                    },
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Palm Rejection (Stylus-Only Draw)'),
                    subtitle: const Text(
                      'When on, stylus draws and fingers pan/zoom.',
                    ),
                    value: settings.palmRejection,
                    onChanged: (v) {
                      setS(
                        () => settings = settings.copyWith(palmRejection: v),
                      );
                      widget.onSettingsChanged(settings);
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Hold-to-Snap Smart Shapes'),
                    subtitle: const Text(
                      'Turn off Live Format, then hold the pen down for 1.2 seconds after drawing a line or shape.',
                    ),
                    value: settings.shapeHoldSnap,
                    onChanged: (v) {
                      setS(
                        () => settings = settings.copyWith(shapeHoldSnap: v),
                      );
                      widget.onSettingsChanged(settings);
                    },
                  ),
                  Row(
                    children: [
                      const Text('Eraser Radius:'),
                      Expanded(
                        child: Slider(
                          value: settings.eraserRadius,
                          min: 8,
                          max: 40,
                          divisions: 16,
                          label: settings.eraserRadius.round().toString(),
                          onChanged: (v) {
                            setS(
                              () =>
                                  settings = settings.copyWith(eraserRadius: v),
                            );
                            widget.onSettingsChanged(settings);
                          },
                        ),
                      ),
                      Text('${settings.eraserRadius.round()}px'),
                    ],
                  ),
                  const Divider(height: 24),
                  const Text(
                    'Optional Study AI Helper',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Enter your provider’s endpoint, model and API key. Ask sends your question and page text to that provider. Charges may apply.',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    initialValue: endpoint,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    smartQuotesType: SmartQuotesType.disabled,
                    smartDashesType: SmartDashesType.disabled,
                    onChanged: (v) {
                      if (Uri.tryParse(v.trim())?.authority !=
                          Uri.tryParse(endpoint.trim())?.authority) {
                        providerKey.clear();
                        apiKey = '';
                      }
                      endpoint = v;
                    },
                    decoration: const InputDecoration(
                      labelText: 'API Endpoint',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    initialValue: modelName,
                    autocorrect: false,
                    enableSuggestions: false,
                    smartQuotesType: SmartQuotesType.disabled,
                    smartDashesType: SmartDashesType.disabled,
                    onChanged: (v) => modelName = v,
                    decoration: const InputDecoration(
                      labelText: 'Model Name',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: providerKey,
                    onChanged: (v) => apiKey = v,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    smartQuotesType: SmartQuotesType.disabled,
                    smartDashesType: SmartDashesType.disabled,
                    decoration: const InputDecoration(
                      labelText: 'API Key (required for remote services)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () {
                final updated = settings.copyWith(
                  aiEndpoint: endpoint.trim(),
                  aiApiKey: apiKey.trim(),
                  aiModel: modelName.trim(),
                );
                widget.onSettingsChanged(updated);
                Navigator.pop(ctx);
              },
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
    // The closing dialog can still paint during its exit animation.
    WidgetsBinding.instance.addPostFrameCallback((_) => providerKey.dispose());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isTablet = width >= 760;
    if (_loadError != null) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: TextButton(
              onPressed: _reloadLibrary,
              child: Text('$_loadError Tap to retry.'),
            ),
          ),
        ),
      );
    }
    final filtered = _filteredNotebooks;
    final trashCount = _notebooks.where((n) => n.isTrashed).length;

    return Scaffold(
      drawer: isTablet
          ? null
          : Drawer(
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 14),
                  child: _buildSidebar(theme, trashCount),
                ),
              ),
            ),
      body: SafeArea(
        child: Row(
          children: [
            if (isTablet)
              SizedBox(
                width: 248,
                child: Material(
                  color: theme.colorScheme.surfaceContainerLow,
                  child: _buildSidebar(theme, trashCount),
                ),
              ),
            Expanded(
              child: Column(
                children: [
                  _buildHeader(theme, isTablet, trashCount),
                  if (widget.storage.recoveryWarnings.isNotEmpty)
                    ListTile(
                      leading: const Icon(Icons.warning_amber),
                      title: const Text('Some original files need recovery'),
                      subtitle: Text(
                        widget.storage.recoveryWarnings.join(', '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (_allTags.isNotEmpty && _filter != _LibraryFilter.trash)
                    _buildTagFilterBar(theme),
                  Expanded(
                    child: _loading
                        ? const Center(child: CircularProgressIndicator())
                        : filtered.isEmpty
                        ? _buildEmptyState(theme)
                        : _isGridView
                        ? _buildGrid(filtered)
                        : _buildList(filtered),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSidebar(ThemeData theme, int trashCount) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 14, 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.edit_note_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'My Notes',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'Notebook library',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            children: [
              _navTile(
                icon: Icons.library_books_rounded,
                label: 'All Notes',
                selected: _filter == _LibraryFilter.all,
                onTap: () => setState(() {
                  _filter = _LibraryFilter.all;
                  _selectedFolderId = null;
                }),
              ),
              _navTile(
                icon: Icons.star_rounded,
                label: 'Favorites',
                selected: _filter == _LibraryFilter.favorites,
                onTap: () => setState(() {
                  _filter = _LibraryFilter.favorites;
                  _selectedFolderId = null;
                }),
              ),
              _navTile(
                icon: Icons.picture_as_pdf_rounded,
                label: 'PDFs',
                selected: _filter == _LibraryFilter.pdfs,
                onTap: () => setState(() {
                  _filter = _LibraryFilter.pdfs;
                  _selectedFolderId = null;
                }),
              ),
              _navTile(
                icon: Icons.delete_outline_rounded,
                label: trashCount > 0 ? 'Trash ($trashCount)' : 'Trash',
                selected: _filter == _LibraryFilter.trash,
                onTap: () => setState(() {
                  _filter = _LibraryFilter.trash;
                  _selectedFolderId = null;
                }),
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    Text(
                      'FOLDERS',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'New Folder',
                      onPressed: () => _createOrEditFolder(),
                      icon: const Icon(
                        Icons.create_new_folder_outlined,
                        size: 19,
                      ),
                    ),
                  ],
                ),
              ),
              for (final f in _folders)
                ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  selected:
                      _filter == _LibraryFilter.folder &&
                      _selectedFolderId == f.id,
                  selectedTileColor: theme.colorScheme.primaryContainer
                      .withValues(alpha: 0.65),
                  leading: Icon(
                    Icons.folder_rounded,
                    color: Color(f.colorValue),
                    size: 20,
                  ),
                  title: Text(
                    f.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: PopupMenuButton<String>(
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    onSelected: (act) {
                      if (act == 'rename') _createOrEditFolder(existing: f);
                      if (act == 'delete') _deleteFolder(f);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'rename',
                        child: Text('Rename / Color'),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(
                          'Delete Folder',
                          style: TextStyle(color: Colors.red),
                        ),
                      ),
                    ],
                  ),
                  onTap: () => setState(() {
                    _filter = _LibraryFilter.folder;
                    _selectedFolderId = f.id;
                  }),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        ListTile(
          dense: true,
          leading: const Icon(Icons.settings_outlined, size: 20),
          title: const Text('Settings'),
          trailing: _backupBusy
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(),
                )
              : PopupMenuButton<String>(
                  tooltip: 'Backup and restore',
                  icon: const Icon(Icons.backup_outlined),
                  onSelected: _backupAction,
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'backup',
                      child: Text('Back up entire library'),
                    ),
                    PopupMenuItem(
                      value: 'restore',
                      child: Text('Restore ZIP backup'),
                    ),
                  ],
                ),
          onTap: _openSettingsDialog,
        ),
      ],
    );
  }

  Widget _navTile({
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return ListTile(
      dense: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      selected: selected,
      selectedTileColor: theme.colorScheme.primaryContainer.withValues(
        alpha: 0.7,
      ),
      leading: Icon(icon, size: 20),
      title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      onTap: onTap,
    );
  }

  Widget _buildHeader(ThemeData theme, bool isTablet, int trashCount) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (!isTablet)
            Builder(
              builder: (ctx) => IconButton(
                onPressed: () => Scaffold.of(ctx).openDrawer(),
                icon: const Icon(Icons.menu_rounded),
              ),
            ),
          SizedBox(
            width: isTablet ? 290 : 210,
            child: TextField(
              onChanged: _search,
              decoration: InputDecoration(
                hintText: 'Search notes, tags & OCR text...',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                isDense: true,
                filled: true,
                fillColor: theme.colorScheme.surfaceContainerLow,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          DropdownButton<NotebookSortBy>(
            value: widget.settings.sortBy,
            underline: const SizedBox.shrink(),
            items: NotebookSortBy.values.map((s) {
              return DropdownMenuItem(value: s, child: Text(s.label));
            }).toList(),
            onChanged: (s) {
              if (s != null) {
                widget.onSettingsChanged(widget.settings.copyWith(sortBy: s));
              }
            },
          ),
          IconButton(
            tooltip: _isGridView ? 'List View' : 'Grid View',
            onPressed: () => setState(() => _isGridView = !_isGridView),
            icon: Icon(
              _isGridView ? Icons.view_list_rounded : Icons.grid_view_rounded,
            ),
          ),
          if (_filter == _LibraryFilter.trash && trashCount > 0)
            FilledButton.tonalIcon(
              onPressed: () async {
                await _deletePermanently(
                  _notebooks.where((n) => n.isTrashed).toList(),
                );
              },
              icon: const Icon(Icons.delete_forever_rounded, size: 18),
              label: const Text('Empty Trash'),
            )
          else ...[
            OutlinedButton.icon(
              onPressed: _quickNote,
              icon: const Icon(Icons.flash_on_rounded, size: 18),
              label: const Text('Quick Note'),
            ),
            OutlinedButton.icon(
              onPressed: _importPdf,
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
              label: const Text('Import PDF'),
            ),
            FilledButton.icon(
              onPressed: _showCreateNotebookDialog,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('New Notebook'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTagFilterBar(ThemeData theme) {
    final tags = _allTags.toList()..sort();
    return SizedBox(
      height: 42,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: FilterChip(
              label: const Text('All Tags'),
              selected: _selectedTag == null,
              onSelected: (_) => setState(() => _selectedTag = null),
            ),
          ),
          for (final t in tags)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilterChip(
                label: Text('#$t'),
                selected: _selectedTag == t,
                onSelected: (_) => setState(() {
                  _selectedTag = _selectedTag == t ? null : t;
                }),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _filter == _LibraryFilter.trash
                  ? Icons.delete_outline_rounded
                  : Icons.menu_book_outlined,
              size: 64,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(height: 12),
            Text(
              _filter == _LibraryFilter.trash
                  ? 'Trash is empty'
                  : 'No notebooks found',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (_filter != _LibraryFilter.trash) ...[
              const SizedBox(height: 6),
              Text(
                'Create a blank notebook or import a textbook/lecture PDF to start annotating.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                children: [
                  FilledButton.icon(
                    onPressed: _showCreateNotebookDialog,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('New Notebook'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _importPdf,
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('Import PDF'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildGrid(List<Notebook> items) {
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 230,
        childAspectRatio: 0.72,
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
      ),
      itemCount: items.length,
      itemBuilder: (context, idx) {
        final nb = items[idx];
        return NotebookCoverWidget(
          notebook: nb,
          folderName: _folderNameOf(nb.folderId),
          onTap: () => _openNotebook(nb),
          onToggleFavorite: () async {
            await widget.storage.saveNotebook(
              nb.copyWith(isFavorite: !nb.isFavorite),
            );
            await _reloadLibrary();
          },
          onMenuAction: (act) => _handleNotebookMenu(nb, act),
        );
      },
    );
  }

  Widget _buildList(List<Notebook> items) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, idx) {
        final nb = items[idx];
        return Card(
          elevation: 0,
          child: ListTile(
            leading: Container(
              width: 36,
              height: 46,
              decoration: BoxDecoration(
                color: Color(nb.cover.colorValue),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(
                nb.isPdfNotebook
                    ? Icons.picture_as_pdf_rounded
                    : Icons.book_rounded,
                color: Colors.white,
                size: 18,
              ),
            ),
            title: Text(
              nb.title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              '${nb.pageCount} pages${nb.tags.isNotEmpty ? ' • ${nb.tags.map((t) => '#$t').join(' ')}' : ''}',
            ),
            trailing: IconButton(
              icon: Icon(
                nb.isFavorite ? Icons.star_rounded : Icons.star_border_rounded,
                color: nb.isFavorite ? const Color(0xFFFACC15) : null,
              ),
              onPressed: () async {
                await widget.storage.saveNotebook(
                  nb.copyWith(isFavorite: !nb.isFavorite),
                );
                await _reloadLibrary();
              },
            ),
            onTap: () => _openNotebook(nb),
          ),
        );
      },
    );
  }
}
