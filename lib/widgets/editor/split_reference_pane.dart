import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../models/note_page.dart';
import '../../models/study_models.dart';
import '../../services/storage_service.dart';
import '../ink_canvas_painter.dart';
import '../paper_painter.dart';
import 'converted_ink_text.dart';

/// Secondary side-by-side notebook / PDF pane for tablet Split-Screen study mode.
class SplitReferencePane extends StatefulWidget {
  const SplitReferencePane({
    super.key,
    required this.storage,
    required this.initialNotebook,
    required this.availableNotebooks,
    required this.onClose,
  });

  final StorageService storage;
  final Notebook initialNotebook;
  final List<Notebook> availableNotebooks;
  final VoidCallback onClose;

  @override
  State<SplitReferencePane> createState() => _SplitReferencePaneState();
}

class _SplitReferencePaneState extends State<SplitReferencePane> {
  late Notebook _notebook;
  int _pageIndex = 0;
  final Map<String, ui.Image> _pdfCache = {};
  final Map<String, Future<File>> _assetFileFutures = {};
  final TransformationController _transformCtrl = TransformationController();
  int _switchRequestId = 0;

  @override
  void initState() {
    super.initState();
    _notebook = widget.initialNotebook;
    _preloadCurrentPdf();
  }

  @override
  void dispose() {
    _transformCtrl.dispose();
    for (final img in _pdfCache.values) {
      img.dispose();
    }
    super.dispose();
  }

  Future<void> _preloadCurrentPdf() async {
    if (_notebook.pages.isEmpty) return;
    final page =
        _notebook.pages[_pageIndex.clamp(0, _notebook.pages.length - 1)];
    final fileName = page.pdfBackgroundFile;
    if (fileName == null) return;
    final key = '${_notebook.id}/$fileName';
    if (_pdfCache.containsKey(key)) return;
    try {
      final file = await widget.storage.getAssetFile(_notebook.id, fileName);
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame().whenComplete(codec.dispose);
      if (!mounted ||
          _notebook.pages.isEmpty ||
          page.id !=
              _notebook
                  .pages[_pageIndex.clamp(0, _notebook.pages.length - 1)]
                  .id ||
          _pdfCache.containsKey(key)) {
        frame.image.dispose();
        return;
      }
      setState(() {
        final old = _pdfCache.values.toList();
        _pdfCache.clear();
        _pdfCache[key] = frame.image;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          for (final image in old) {
            image.dispose();
          }
        });
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not display the reference PDF page.'),
          ),
        );
      }
    }
  }

  Future<void> _switchNotebook(String id) async {
    final requestId = ++_switchRequestId;
    final loaded = await widget.storage.loadNotebook(id);
    if (loaded == null || !mounted || requestId != _switchRequestId) return;
    setState(() {
      _notebook = loaded;
      _pageIndex = 0;
      _assetFileFutures.clear();
      _transformCtrl.value = Matrix4.identity();
    });
    await _preloadCurrentPdf();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pages = _notebook.pages;
    final safeIdx = pages.isEmpty ? 0 : _pageIndex.clamp(0, pages.length - 1);
    final NotePage? page = pages.isEmpty ? null : pages[safeIdx];

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        border: Border(
          left: BorderSide(color: theme.colorScheme.outlineVariant, width: 1.5),
        ),
      ),
      child: Column(
        children: [
          // Header bar
          Container(
            color: theme.colorScheme.surfaceContainerLow,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: [
                const Icon(Icons.vertical_split_rounded, size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      isDense: true,
                      value:
                          widget.availableNotebooks.any(
                            (n) => n.id == _notebook.id,
                          )
                          ? _notebook.id
                          : null,
                      items: widget.availableNotebooks.map((n) {
                        return DropdownMenuItem(
                          value: n.id,
                          child: Text(
                            n.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        );
                      }).toList(),
                      onChanged: (id) {
                        if (id != null) _switchNotebook(id);
                      },
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Previous page',
                  onPressed: safeIdx > 0
                      ? () {
                          setState(() => _pageIndex = safeIdx - 1);
                          _preloadCurrentPdf();
                        }
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded, size: 20),
                ),
                Text(
                  pages.isEmpty ? '0/0' : '${safeIdx + 1}/${pages.length}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Next page',
                  onPressed: safeIdx < pages.length - 1
                      ? () {
                          setState(() => _pageIndex = safeIdx + 1);
                          _preloadCurrentPdf();
                        }
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded, size: 20),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Close Split View',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
          ),
          // Zoomable reference page view
          Expanded(
            child: page == null
                ? const Center(child: Text('Empty notebook'))
                : Container(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.45,
                    ),
                    child: InteractiveViewer(
                      transformationController: _transformCtrl,
                      minScale: 0.4,
                      maxScale: 4.0,
                      boundaryMargin: const EdgeInsets.all(120),
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.contain,
                          child: Container(
                            width: page.width,
                            height: page.height,
                            margin: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.14),
                                  blurRadius: 14,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: CustomPaint(
                                    painter: PaperPainter(
                                      template: page.template,
                                      paperColor: page.paperColor,
                                      pdfBackgroundHeight:
                                          page.pdfBackgroundHeight,
                                      pdfImage: page.pdfBackgroundFile != null
                                          ? _pdfCache['${_notebook.id}/${page.pdfBackgroundFile}']
                                          : null,
                                    ),
                                  ),
                                ),
                                for (final img in page.images)
                                  Positioned(
                                    left: img.x,
                                    top: img.y,
                                    width: img.width,
                                    height: img.height,
                                    child: FutureBuilder<File>(
                                      future: _assetFileFutures.putIfAbsent(
                                        '${_notebook.id}/${img.imageFileName}',
                                        () => widget.storage.getAssetFile(
                                          _notebook.id,
                                          img.imageFileName,
                                        ),
                                      ),
                                      builder: (_, snap) {
                                        if (!snap.hasData ||
                                            !snap.data!.existsSync()) {
                                          return const SizedBox.shrink();
                                        }
                                        return Image.file(
                                          snap.data!,
                                          fit: BoxFit.fill,
                                        );
                                      },
                                    ),
                                  ),
                                for (final sn in page.stickyNotes)
                                  Positioned(
                                    left: sn.x,
                                    top: sn.y,
                                    width: sn.width,
                                    height: sn.minimized ? 44 : sn.height,
                                    child: Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: sn.color.fill,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: sn.color.border,
                                        ),
                                      ),
                                      child: Text(
                                        sn.text,
                                        style: TextStyle(
                                          color: sn.color.textColor,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ),
                                Positioned.fill(
                                  child: CustomPaint(
                                    painter: InkCanvasPainter(
                                      strokes: page.strokes,
                                      shapes: page.shapes,
                                    ),
                                  ),
                                ),
                                for (final tb in page.textBoxes)
                                  Positioned(
                                    left: tb.x,
                                    top: tb.y,
                                    width: tb.width,
                                    height: tb.height,
                                    child: Padding(
                                      padding: const EdgeInsets.all(6),
                                      child:
                                          tb.isConvertedText &&
                                              tb.text.isNotEmpty
                                          ? ConvertedInkText(tb)
                                          : Text(
                                              tb.text,
                                              textAlign: tb.align
                                                  .toFlutterTextAlign(),
                                              style: TextStyle(
                                                color: Color(tb.colorValue),
                                                fontFamily: tb.fontFamily,
                                                fontSize: tb.fontSize,
                                                fontWeight: tb.bold
                                                    ? FontWeight.w700
                                                    : FontWeight.w400,
                                                fontStyle: tb.italic
                                                    ? FontStyle.italic
                                                    : FontStyle.normal,
                                              ),
                                            ),
                                    ),
                                  ),
                                for (final tape in page.tapes)
                                  Positioned.fromRect(
                                    rect: tape.rect,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: Color(tape.colorValue)
                                            .withValues(
                                              alpha: tape.revealed ? .16 : 1,
                                            ),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
