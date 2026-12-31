import '../models/study_models.dart';

String _key(String name) => name.trim().toLowerCase();

/// Return null when the requested name can be kept.
String? nameSuggestion(String requested, Iterable<String> siblings) {
  final names = siblings.map(_key).toSet();
  if (!names.contains(_key(requested))) return null;
  final base = requested.trim().replaceFirst(RegExp(r' \([1-9]\d*\)$'), '');
  var index = 1;
  while (names.contains(_key('$base ($index)'))) {
    index++;
  }
  return '$base ($index)';
}

String notebookTitle(String input, [Notebook? existing]) => input.trim().isEmpty
    ? existing?.title ?? 'Untitled Notebook'
    : input.trim();

String? notebookSuggestion(
  Iterable<Notebook> books,
  String input,
  String? folderId, {
  Notebook? existing,
}) {
  final title = notebookTitle(input, existing);
  // Allow metadata edits to legacy duplicates without forcing a rename.
  if (existing != null &&
      existing.folderId == folderId &&
      _key(existing.title) == _key(title)) {
    return null;
  }
  return nameSuggestion(title, [
    for (final book in books)
      if (!book.isTrashed &&
          book.folderId == folderId &&
          book.id != existing?.id)
        book.title,
  ]);
}

String? folderSuggestion(
  Iterable<FolderItem> folders,
  String input, {
  FolderItem? existing,
}) {
  if (existing != null && _key(existing.name) == _key(input)) return null;
  return nameSuggestion(input, [
    for (final folder in folders)
      if (folder.parentId == existing?.parentId && folder.id != existing?.id)
        folder.name,
  ]);
}
