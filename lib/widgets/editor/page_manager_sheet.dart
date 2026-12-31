import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../models/enums.dart';
import '../../models/note_page.dart';

class PageManagerSheet extends StatelessWidget {
  const PageManagerSheet({
    super.key,
    required this.pages,
    required this.currentPageIndex,
    this.pagesListenable,
    this.currentPageIndexListenable,
    required this.onSelectPage,
    required this.onAddPage,
    required this.onDuplicatePage,
    required this.onDeletePage,
    required this.onMovePage,
    required this.onUpdatePageStyle,
    required this.onUpdateBookmark,
  });

  final List<NotePage> pages;
  final int currentPageIndex;
  final ValueListenable<List<NotePage>>? pagesListenable;
  final ValueListenable<int>? currentPageIndexListenable;
  final void Function(int index) onSelectPage;
  final void Function(int insertIndex) onAddPage;
  final void Function(int index) onDuplicatePage;
  final void Function(int index) onDeletePage;
  final void Function(int fromIndex, int toIndex) onMovePage;
  final void Function(int index, PaperTemplate template, PaperColorPreset color)
  onUpdatePageStyle;
  final void Function(int index, String? bookmarkTitle) onUpdateBookmark;

  @override
  Widget build(BuildContext context) {
    if (pagesListenable != null) {
      return ValueListenableBuilder<List<NotePage>>(
        valueListenable: pagesListenable!,
        builder: (context, livePages, _) {
          if (currentPageIndexListenable != null) {
            return ValueListenableBuilder<int>(
              valueListenable: currentPageIndexListenable!,
              builder: (context, liveIdx, _) =>
                  _buildDialog(context, livePages, liveIdx),
            );
          }
          return _buildDialog(context, livePages, currentPageIndex);
        },
      );
    }
    return _buildDialog(context, pages, currentPageIndex);
  }

  Widget _buildDialog(
    BuildContext context,
    List<NotePage> pages,
    int currentPageIndex,
  ) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: 780,
        height: 580,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
              child: Row(
                children: [
                  const Icon(Icons.grid_view_rounded),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Pages (${pages.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      onAddPage(pages.length);
                    },
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add Page at End'),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.all(16),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 200,
                  childAspectRatio: 0.72,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14,
                ),
                itemCount: pages.length,
                itemBuilder: (context, index) {
                  final p = pages[index];
                  final selected = index == currentPageIndex;
                  return InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () {
                      Navigator.pop(context);
                      onSelectPage(index);
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: p.paperColor.background,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selected
                              ? theme.colorScheme.primary
                              : theme.colorScheme.outlineVariant,
                          width: selected ? 2.5 : 1.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 6,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? theme.colorScheme.primary
                                          : Colors.black.withValues(
                                              alpha: 0.65,
                                            ),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      'Page ${index + 1}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (p.isBookmarked)
                                const Icon(
                                  Icons.bookmark_rounded,
                                  color: Color(0xFFF59E0B),
                                  size: 20,
                                ),
                              PopupMenuButton<String>(
                                padding: EdgeInsets.zero,
                                iconSize: 18,
                                iconColor: p.paperColor.defaultInkColor,
                                onSelected: (action) async {
                                  switch (action) {
                                    case 'insert_after':
                                      Navigator.pop(context);
                                      onAddPage(index + 1);
                                      break;
                                    case 'duplicate':
                                      onDuplicatePage(index);
                                      break;
                                    case 'move_left':
                                      if (index > 0) {
                                        onMovePage(index, index - 1);
                                      }
                                      break;
                                    case 'move_right':
                                      if (index < pages.length - 1) {
                                        onMovePage(index, index + 1);
                                      }
                                      break;
                                    case 'template':
                                      await _pickTemplateDialog(
                                        context,
                                        index,
                                        p,
                                      );
                                      break;
                                    case 'bookmark':
                                      await _editBookmarkDialog(
                                        context,
                                        index,
                                        p,
                                      );
                                      break;
                                    case 'delete':
                                      if (pages.length > 1) {
                                        onDeletePage(index);
                                      }
                                      break;
                                  }
                                },
                                itemBuilder: (_) => [
                                  const PopupMenuItem(
                                    value: 'insert_after',
                                    child: Text('Insert Blank Page After'),
                                  ),
                                  const PopupMenuItem(
                                    value: 'duplicate',
                                    child: Text('Duplicate Page'),
                                  ),
                                  const PopupMenuItem(
                                    value: 'template',
                                    child: Text('Paper Template & Color'),
                                  ),
                                  const PopupMenuItem(
                                    value: 'bookmark',
                                    child: Text('Set / Clear Bookmark'),
                                  ),
                                  if (index > 0)
                                    const PopupMenuItem(
                                      value: 'move_left',
                                      child: Text('Move Earlier'),
                                    ),
                                  if (index < pages.length - 1)
                                    const PopupMenuItem(
                                      value: 'move_right',
                                      child: Text('Move Later'),
                                    ),
                                  if (pages.length > 1)
                                    const PopupMenuItem(
                                      value: 'delete',
                                      child: Text(
                                        'Delete Page',
                                        style: TextStyle(color: Colors.red),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  p.pdfBackgroundFile != null
                                      ? Icons.picture_as_pdf_rounded
                                      : p.template.icon,
                                  size: 32,
                                  color: p.paperColor.defaultInkColor
                                      .withValues(alpha: 0.65),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  p.pdfBackgroundFile != null
                                      ? 'PDF Page'
                                      : p.template.label,
                                  style: TextStyle(
                                    color: p.paperColor.defaultInkColor,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (p.isBookmarked) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    p.bookmarkTitle!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFD97706),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 6),
                                Text(
                                  '${p.strokes.length} strokes • ${p.textBoxes.length} text',
                                  style: TextStyle(
                                    color: p.paperColor.defaultInkColor
                                        .withValues(alpha: 0.55),
                                    fontSize: 10.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickTemplateDialog(
    BuildContext context,
    int index,
    NotePage page,
  ) async {
    var template = page.template;
    var color = page.paperColor;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('Page ${index + 1} Paper'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Template',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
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
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: PaperColorPreset.values.map((c) {
                    return ChoiceChip(
                      avatar: CircleAvatar(backgroundColor: c.background),
                      label: Text(c.label),
                      selected: color == c,
                      onSelected: (_) => setS(() => color = c),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      final liveIndex = (pagesListenable?.value ?? pages).indexWhere(
        (p) => p.id == page.id,
      );
      if (liveIndex != -1) {
        onUpdatePageStyle(liveIndex, template, color);
      }
    }
  }

  Future<void> _editBookmarkDialog(
    BuildContext context,
    int index,
    NotePage page,
  ) async {
    var title = page.bookmarkTitle ?? '';
    final ok = await showDialog<String?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Bookmark Page ${index + 1}'),
        content: TextFormField(
          initialValue: title,
          onChanged: (value) => title = value,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Bookmark Title (leave empty to remove)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          if (page.isBookmarked)
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child: const Text('Remove'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, title.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != null) {
      final liveIndex = (pagesListenable?.value ?? pages).indexWhere(
        (p) => p.id == page.id,
      );
      if (liveIndex != -1) {
        onUpdateBookmark(liveIndex, ok.isEmpty ? null : ok);
      }
    }
  }
}
