import 'package:flutter/material.dart';

import '../models/enums.dart';
import '../models/study_models.dart';

class NotebookCoverWidget extends StatelessWidget {
  const NotebookCoverWidget({
    super.key,
    required this.notebook,
    this.folderName,
    required this.onTap,
    required this.onToggleFavorite,
    required this.onMenuAction,
  });

  final Notebook notebook;
  final String? folderName;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;
  final void Function(String action) onMenuAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final coverColor = Color(notebook.cover.colorValue);
    final accentColor = Color(notebook.cover.accentColorValue);
    final isDarkCover = coverColor.computeLuminance() < 0.42;
    final fgColor = isDarkCover ? Colors.white : const Color(0xFF1E293B);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Cover art preview
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.12),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                    gradient: notebook.cover.style == CoverStyle.gradient
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [coverColor, accentColor],
                          )
                        : null,
                    color: notebook.cover.style == CoverStyle.gradient
                        ? null
                        : coverColor,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    children: [
                      if (notebook.cover.style == CoverStyle.striped)
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          width: 22,
                          child: Container(color: accentColor),
                        ),
                      if (notebook.cover.style == CoverStyle.minimal)
                        Positioned.fill(
                          child: Container(
                            margin: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: fgColor.withValues(alpha: 0.35),
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                      // Title label box on cover
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(26, 20, 14, 14),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(
                                alpha: notebook.cover.style == CoverStyle.minimal
                                    ? 0.18
                                    : 0.9,
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              notebook.title,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: notebook.cover.style == CoverStyle.minimal
                                    ? fgColor
                                    : const Color(0xFF0F172A),
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                height: 1.25,
                              ),
                            ),
                          ),
                        ),
                      ),
                      // Top badges
                      Positioned(
                        top: 8,
                        left: 26,
                        child: Row(
                          children: [
                            if (notebook.isPdfNotebook)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'PDF',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Positioned(
                        top: 4,
                        right: 4,
                        child: IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: notebook.isFavorite
                              ? 'Remove favorite'
                              : 'Add favorite',
                          icon: Icon(
                            notebook.isFavorite
                                ? Icons.star_rounded
                                : Icons.star_border_rounded,
                            color: notebook.isFavorite
                                ? const Color(0xFFFACC15)
                                : fgColor.withValues(alpha: 0.85),
                            size: 22,
                          ),
                          onPressed: onToggleFavorite,
                        ),
                      ),
                      Positioned(
                        bottom: 6,
                        right: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.38),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${notebook.pageCount}p',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Title & menu row
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          notebook.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _subtitleText(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    padding: EdgeInsets.zero,
                    iconSize: 20,
                    onSelected: onMenuAction,
                    itemBuilder: (context) => notebook.isTrashed
                        ? const [
                            PopupMenuItem(
                              value: 'restore',
                              child: ListTile(
                                leading: Icon(Icons.restore_rounded),
                                title: Text('Restore'),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            PopupMenuItem(
                              value: 'delete_forever',
                              child: ListTile(
                                leading: Icon(
                                  Icons.delete_forever_rounded,
                                  color: Colors.red,
                                ),
                                title: Text(
                                  'Delete Forever',
                                  style: TextStyle(color: Colors.red),
                                ),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ]
                        : const [
                            PopupMenuItem(
                              value: 'open',
                              child: ListTile(
                                leading: Icon(Icons.edit_note_rounded),
                                title: Text('Open'),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            PopupMenuItem(
                              value: 'split',
                              child: ListTile(
                                leading: Icon(Icons.vertical_split_rounded),
                                title: Text('Open in Split View'),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            PopupMenuItem(
                              value: 'edit',
                              child: ListTile(
                                leading: Icon(Icons.tune_rounded),
                                title: Text('Rename / Folder / Tags'),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            PopupMenuItem(
                              value: 'duplicate',
                              child: ListTile(
                                leading: Icon(Icons.copy_rounded),
                                title: Text('Duplicate'),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            PopupMenuItem(
                              value: 'export_pdf',
                              child: ListTile(
                                leading: Icon(Icons.picture_as_pdf_rounded),
                                title: Text('Export PDF'),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            PopupMenuItem(
                              value: 'export_zip',
                              child: ListTile(
                                leading: Icon(Icons.archive_rounded),
                                title: Text('Export Backup (.zip)'),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            PopupMenuDivider(),
                            PopupMenuItem(
                              value: 'trash',
                              child: ListTile(
                                leading: Icon(
                                  Icons.delete_outline_rounded,
                                  color: Colors.red,
                                ),
                                title: Text(
                                  'Move to Trash',
                                  style: TextStyle(color: Colors.red),
                                ),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ],
                  ),
                ],
              ),
              if (notebook.tags.isNotEmpty) ...[
                const SizedBox(height: 4),
                Wrap(
                  spacing: 4,
                  runSpacing: 2,
                  children: notebook.tags.take(3).map((tag) {
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.secondaryContainer
                            .withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '#$tag',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _subtitleText() {
    final dt = DateTime.fromMillisecondsSinceEpoch(notebook.updatedAtMs);
    final dateStr =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    if (folderName != null && folderName!.isNotEmpty) {
      return '$folderName • $dateStr';
    }
    return dateStr;
  }
}
