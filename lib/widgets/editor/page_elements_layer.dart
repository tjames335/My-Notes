import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/enums.dart';
import '../../models/ink_models.dart';
import '../../models/note_page.dart';
import '../../services/storage_service.dart';
import 'capitalization_dialog.dart';
import 'color_picker_dialog.dart';
import 'converted_ink_text.dart';

enum PageElementsLayerPart { all, underInk, overInk }

class PageElementsLayer extends StatefulWidget {
  const PageElementsLayer({
    super.key,
    required this.notebookId,
    required this.page,
    required this.storage,
    required this.activeTool,
    required this.studyMode,
    required this.selectedElementId,
    required this.selectedLassoTapeIds,
    required this.selectedLassoTextIds,
    required this.selectedLassoStickyIds,
    required this.selectedLassoImageIds,
    required this.lassoDelta,
    this.part = PageElementsLayerPart.all,
    this.recentColors = const [],
    this.onElementInteractionChanged,
    required this.onSelectElement,
    required this.onUpdateTextBox,
    this.onMoveTextBox,
    this.onResizeTextBox,
    required this.onDeleteTextBox,
    this.onRestoreInk,
    this.onMoveConversion,
    this.onRestoreConversion,
    this.onCorrectCase,
    this.onDeleteConversion,
    required this.onUpdateStickyNote,
    this.onMoveStickyNote,
    this.onResizeStickyNote,
    required this.onDeleteStickyNote,
    required this.onUpdateImage,
    this.onMoveImage,
    this.onResizeImage,
    required this.onDeleteImage,
    required this.onUpdateTape,
    this.onMoveTape,
    this.onResizeTape,
    required this.onDeleteTape,
    required this.onToggleTapeReveal,
    required this.onEditBegin,
  });

  final String notebookId;
  final NotePage page;
  final StorageService storage;
  final PenToolType activeTool;
  final bool studyMode;
  final String? selectedElementId;
  final Set<String> selectedLassoTapeIds;
  final Set<String> selectedLassoTextIds;
  final Set<String> selectedLassoStickyIds;
  final Set<String> selectedLassoImageIds;
  final Offset lassoDelta;
  final PageElementsLayerPart part;
  final List<int> recentColors;
  final void Function(bool active)? onElementInteractionChanged;
  final void Function(String? id) onSelectElement;
  final void Function(TextElement updated, {bool recordUndo}) onUpdateTextBox;
  final void Function(String id, Offset delta)? onMoveTextBox;
  final void Function(String id, Offset delta)? onResizeTextBox;
  final void Function(String id) onDeleteTextBox;
  final ValueChanged<TextElement>? onRestoreInk;
  final void Function(InkConversion entry, Offset delta)? onMoveConversion;
  final ValueChanged<InkConversion>? onRestoreConversion;
  final ValueChanged<InkConversion>? onCorrectCase;
  final ValueChanged<InkConversion>? onDeleteConversion;
  final void Function(StickyNoteElement updated, {bool recordUndo})
  onUpdateStickyNote;
  final void Function(String id, Offset delta)? onMoveStickyNote;
  final void Function(String id, Offset delta)? onResizeStickyNote;
  final void Function(String id) onDeleteStickyNote;
  final void Function(ImageElement updated, {bool recordUndo}) onUpdateImage;
  final void Function(String id, Offset delta)? onMoveImage;
  final void Function(String id, Offset delta)? onResizeImage;
  final void Function(String id) onDeleteImage;
  final void Function(RecallTapeElement updated, {bool recordUndo})
  onUpdateTape;
  final void Function(String id, Offset delta)? onMoveTape;
  final void Function(String id, Offset delta)? onResizeTape;
  final void Function(String id) onDeleteTape;
  final void Function(String id) onToggleTapeReveal;
  final VoidCallback onEditBegin;

  static Future<void> openStickyEditorDialog(
    BuildContext context, {
    required StickyNoteElement stickyNote,
    required VoidCallback onEditBegin,
    required void Function(StickyNoteElement updated, {bool recordUndo})
    onUpdateStickyNote,
  }) async {
    var draft = stickyNote.text;
    var color = stickyNote.color;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Edit Sticky Note'),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    initialValue: draft,
                    onChanged: (v) => draft = v,
                    autofocus: true,
                    maxLines: 6,
                    minLines: 3,
                    keyboardType: TextInputType.multiline,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      hintText: 'Write your reminder or summary...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: StickyColor.values.map((c) {
                      return ChoiceChip(
                        avatar: CircleAvatar(backgroundColor: c.fill),
                        label: Text(c.label),
                        selected: color == c,
                        onSelected: (_) => setS(() => color = c),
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
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true && context.mounted) {
      onEditBegin();
      onUpdateStickyNote(
        stickyNote.copyWith(text: draft, color: color, minimized: false),
        recordUndo: false,
      );
    }
  }

  @override
  State<PageElementsLayer> createState() => _PageElementsLayerState();
}

class _PageElementsLayerState extends State<PageElementsLayer> {
  final Map<String, File> _resolvedFiles = {};
  final Set<String> _resolvingKeys = {};

  bool get _allowElementInteraction =>
      !widget.activeTool.isInkTool &&
      !widget.activeTool.isEraser &&
      widget.activeTool != PenToolType.shape;

  @override
  void initState() {
    super.initState();
    _resolveMissingAssets();
  }

  @override
  void didUpdateWidget(covariant PageElementsLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notebookId != widget.notebookId ||
        oldWidget.page.images != widget.page.images) {
      _resolveMissingAssets();
    }
  }

  void _resolveMissingAssets() {
    for (final img in widget.page.images) {
      final key = '${widget.notebookId}/${img.imageFileName}';
      if (_resolvedFiles.containsKey(key) || _resolvingKeys.contains(key)) {
        continue;
      }
      _resolvingKeys.add(key);
      widget.storage
          .getAssetFile(widget.notebookId, img.imageFileName)
          .then((f) {
            _resolvingKeys.remove(key);
            if (!mounted) return;
            setState(() {
              _resolvedFiles[key] = f;
            });
          })
          .catchError((_) {
            _resolvingKeys.remove(key);
          });
    }
  }

  @override
  Widget build(BuildContext context) {
    final includeUnder =
        widget.part == PageElementsLayerPart.all ||
        widget.part == PageElementsLayerPart.underInk;
    final includeOver =
        widget.part == PageElementsLayerPart.all ||
        widget.part == PageElementsLayerPart.overInk;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (includeUnder) ...[
          // 1. Inserted Images (below ink so handwriting on images is visible)
          for (final img in widget.page.images) _buildImageItem(context, img),

          // 2. Sticky Notes (below ink so both typing and handwriting on sticky notes work)
          for (final sn in widget.page.stickyNotes)
            _buildStickyItem(context, sn),
        ],

        if (includeOver) ...[
          // 3. Typed Text Boxes & transformed ink-conversion words
          for (final tb in widget.page.textBoxes) _buildTextItem(context, tb),
          for (final conv in widget.page.conversions)
            _buildConversionItem(context, conv),

          // 4. Active Recall Tape strips (above ink and text to mask answers)
          for (final tape in widget.page.tapes) _buildTapeItem(context, tape),

          // 5. Selected element border, action chip & resize handle rendered
          // directly in the page-sized Stack so they are always inside hit-test bounds.
          ..._buildSelectedControls(context),
        ],
      ],
    );
  }

  Widget _buildImageItem(BuildContext context, ImageElement img) {
    final isLassoed = widget.selectedLassoImageIds.contains(img.id);
    final dx = isLassoed ? widget.lassoDelta.dx : 0.0;
    final dy = isLassoed ? widget.lassoDelta.dy : 0.0;
    final isSelected = widget.selectedElementId == img.id || isLassoed;
    final assetKey = '${widget.notebookId}/${img.imageFileName}';
    final resolvedFile = _resolvedFiles[assetKey];

    return Positioned(
      left: img.x + dx,
      top: img.y + dy,
      width: img.width,
      height: img.height,
      child: IgnorePointer(
        ignoring: !_allowElementInteraction,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onSelectElement(img.id),
          onPanStart: (_) {
            widget.onElementInteractionChanged?.call(true);
            widget.onSelectElement(img.id);
            widget.onEditBegin();
          },
          onPanUpdate: (d) {
            if (widget.onMoveImage != null) {
              widget.onMoveImage!(img.id, d.delta);
            } else {
              widget.onUpdateImage(
                img.copyWith(x: img.x + d.delta.dx, y: img.y + d.delta.dy),
                recordUndo: false,
              );
            }
          },
          onPanEnd: (_) => widget.onElementInteractionChanged?.call(false),
          onPanCancel: () => widget.onElementInteractionChanged?.call(false),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Opacity(
                opacity: img.opacity.clamp(0.1, 1.0),
                child: resolvedFile == null || !resolvedFile.existsSync()
                    ? Container(
                        color: Colors.grey.withValues(alpha: 0.2),
                        child: const Icon(Icons.broken_image_outlined),
                      )
                    : Image.file(
                        resolvedFile,
                        fit: BoxFit.fill,
                        gaplessPlayback: true,
                      ),
              ),
              if (isSelected && widget.part == PageElementsLayerPart.all)
                IgnorePointer(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: const Color(0xFF4F46E5),
                        width: 2,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTextItem(BuildContext context, TextElement tb) {
    final isLassoed = widget.selectedLassoTextIds.contains(tb.id);
    final dx = isLassoed ? widget.lassoDelta.dx : 0.0;
    final dy = isLassoed ? widget.lassoDelta.dy : 0.0;
    final isSelected = widget.selectedElementId == tb.id || isLassoed;

    return Positioned(
      left: tb.x + dx,
      top: tb.y + dy,
      width: tb.width,
      height: tb.height,
      child: IgnorePointer(
        ignoring: !_allowElementInteraction,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onSelectElement(tb.id),
          onDoubleTap: () => _openTextEditor(context, tb),
          onPanStart: (_) {
            widget.onElementInteractionChanged?.call(true);
            widget.onSelectElement(tb.id);
            widget.onEditBegin();
          },
          onPanUpdate: (d) {
            if (widget.onMoveTextBox != null) {
              widget.onMoveTextBox!(tb.id, d.delta);
            } else {
              widget.onUpdateTextBox(
                tb.copyWith(x: tb.x + d.delta.dx, y: tb.y + d.delta.dy),
                recordUndo: false,
              );
            }
          },
          onPanEnd: (_) => widget.onElementInteractionChanged?.call(false),
          onPanCancel: () => widget.onElementInteractionChanged?.call(false),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: tb.bgColorValue != null
                  ? Color(tb.bgColorValue!)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            foregroundDecoration: isSelected
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: const Color(0xFF4F46E5),
                      width: 1.6,
                    ),
                  )
                : null,
            child: tb.isConvertedText && tb.text.isNotEmpty
                ? ConvertedInkText(tb)
                : Text(
                    tb.text.isEmpty ? 'Double-tap to edit text' : tb.text,
                    textAlign: tb.align.toFlutterTextAlign(),
                    style: TextStyle(
                      color: tb.text.isEmpty
                          ? Color(tb.colorValue).withValues(alpha: 0.45)
                          : Color(tb.colorValue),
                      fontFamily: tb.fontFamily,
                      fontFamilyFallback: const ['NotoMyanmar'],
                      fontSize: tb.fontSize,
                      fontWeight: tb.bold ? FontWeight.w700 : FontWeight.w400,
                      fontStyle: tb.italic
                          ? FontStyle.italic
                          : FontStyle.normal,
                      letterSpacing: 0.0,
                      wordSpacing: 0.0,
                      height: 1.35,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildStickyItem(BuildContext context, StickyNoteElement sn) {
    final isLassoed = widget.selectedLassoStickyIds.contains(sn.id);
    final dx = isLassoed ? widget.lassoDelta.dx : 0.0;
    final dy = isLassoed ? widget.lassoDelta.dy : 0.0;
    final isSelected = widget.selectedElementId == sn.id || isLassoed;

    return Positioned(
      left: sn.x + dx,
      top: sn.y + dy,
      width: sn.width,
      height: sn.minimized ? 44 : sn.height,
      child: IgnorePointer(
        ignoring: !_allowElementInteraction,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onSelectElement(sn.id),
          onDoubleTap: () => PageElementsLayer.openStickyEditorDialog(
            context,
            stickyNote: sn,
            onEditBegin: widget.onEditBegin,
            onUpdateStickyNote: widget.onUpdateStickyNote,
          ),
          onPanStart: (_) {
            widget.onElementInteractionChanged?.call(true);
            widget.onSelectElement(sn.id);
            widget.onEditBegin();
          },
          onPanUpdate: (d) {
            if (widget.onMoveStickyNote != null) {
              widget.onMoveStickyNote!(sn.id, d.delta);
            } else {
              widget.onUpdateStickyNote(
                sn.copyWith(x: sn.x + d.delta.dx, y: sn.y + d.delta.dy),
                recordUndo: false,
              );
            }
          },
          onPanEnd: (_) => widget.onElementInteractionChanged?.call(false),
          onPanCancel: () => widget.onElementInteractionChanged?.call(false),
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 8, 8),
            decoration: BoxDecoration(
              color: sn.color.fill,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected ? const Color(0xFF4F46E5) : sn.color.border,
                width: isSelected ? 2.2 : 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.sticky_note_2_rounded,
                      size: 14,
                      color: sn.color.textColor.withValues(alpha: 0.7),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        sn.minimized ? sn.text : 'Sticky Note',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: sn.color.textColor.withValues(alpha: 0.7),
                          fontFamilyFallback: const ['NotoMyanmar'],
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: () {
                        widget.onEditBegin();
                        widget.onUpdateStickyNote(
                          sn.copyWith(minimized: !sn.minimized),
                          recordUndo: false,
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          sn.minimized
                              ? Icons.expand_more_rounded
                              : Icons.expand_less_rounded,
                          size: 18,
                          color: sn.color.textColor,
                        ),
                      ),
                    ),
                  ],
                ),
                if (!sn.minimized) ...[
                  const SizedBox(height: 4),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Text(
                        sn.text.isEmpty
                            ? 'Double-tap to write note...'
                            : sn.text,
                        style: TextStyle(
                          color: sn.text.isEmpty
                              ? sn.color.textColor.withValues(alpha: 0.5)
                              : sn.color.textColor,
                          fontFamilyFallback: const ['NotoMyanmar'],
                          fontSize: 14,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildConversionItem(BuildContext context, InkConversion entry) {
    final bounds = entry.boundsIn(widget.page.strokes);
    if (bounds == null) return const SizedBox.shrink();
    final isSelected = widget.selectedElementId == entry.selectionId;

    return Positioned.fromRect(
      rect: bounds,
      child: IgnorePointer(
        ignoring: !_allowElementInteraction,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onSelectElement(entry.selectionId),
          onPanStart: (_) {
            widget.onElementInteractionChanged?.call(true);
            widget.onSelectElement(entry.selectionId);
            widget.onEditBegin();
          },
          onPanUpdate: (d) {
            widget.onMoveConversion?.call(entry, d.delta);
          },
          onPanEnd: (_) => widget.onElementInteractionChanged?.call(false),
          onPanCancel: () => widget.onElementInteractionChanged?.call(false),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: isSelected
                  ? Border.all(color: const Color(0xFF4F46E5), width: 1.6)
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTapeItem(BuildContext context, RecallTapeElement tape) {
    final isLassoed = widget.selectedLassoTapeIds.contains(tape.id);
    final dx = isLassoed ? widget.lassoDelta.dx : 0.0;
    final dy = isLassoed ? widget.lassoDelta.dy : 0.0;
    final isSelected = widget.selectedElementId == tape.id || isLassoed;
    final interactive = widget.studyMode || _allowElementInteraction;

    return Positioned(
      left: tape.x + dx,
      top: tape.y + dy,
      width: tape.width,
      height: tape.height,
      child: IgnorePointer(
        ignoring: !interactive,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (widget.studyMode) {
              widget.onToggleTapeReveal(tape.id);
            } else {
              widget.onSelectElement(tape.id);
            }
          },
          onPanStart: widget.studyMode
              ? null
              : (_) {
                  widget.onElementInteractionChanged?.call(true);
                  widget.onSelectElement(tape.id);
                  widget.onEditBegin();
                },
          onPanUpdate: widget.studyMode
              ? null
              : (d) {
                  if (widget.onMoveTape != null) {
                    widget.onMoveTape!(tape.id, d.delta);
                  } else {
                    widget.onUpdateTape(
                      tape.copyWith(
                        x: tape.x + d.delta.dx,
                        y: tape.y + d.delta.dy,
                      ),
                      recordUndo: false,
                    );
                  }
                },
          onPanEnd: widget.studyMode
              ? null
              : (_) => widget.onElementInteractionChanged?.call(false),
          onPanCancel: widget.studyMode
              ? null
              : () => widget.onElementInteractionChanged?.call(false),
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: tape.revealed ? 0.16 : 1.0,
            child: Container(
              decoration: BoxDecoration(
                color: Color(tape.colorValue).withValues(alpha: 1.0),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: isSelected
                      ? Colors.white
                      : Colors.black.withValues(alpha: 0.2),
                  width: isSelected ? 2 : 1,
                ),
              ),
              child: Center(
                child: widget.studyMode
                    ? Icon(
                        tape.revealed
                            ? Icons.visibility_rounded
                            : Icons.visibility_off_rounded,
                        size: 16,
                        color: Colors.white.withValues(alpha: 0.85),
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSelectedControls(BuildContext context) {
    final selId = widget.selectedElementId;
    if (selId == null || !_allowElementInteraction) return const [];

    // Selected Image controls
    for (final img in widget.page.images) {
      if (img.id == selId) {
        final chipTop = _chipTopFor(img.y, img.height);
        final chipLeft = _chipLeftFor(img.x, 100);
        return [
          if (widget.part == PageElementsLayerPart.overInk)
            Positioned(
              left: img.x,
              top: img.y,
              width: img.width,
              height: img.height,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: const Color(0xFF4F46E5),
                      width: 2.2,
                    ),
                  ),
                ),
              ),
            ),
          _actionChip(
            top: chipTop,
            left: chipLeft,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) {
                  widget.onElementInteractionChanged?.call(true);
                  widget.onSelectElement(img.id);
                  widget.onEditBegin();
                },
                onPanUpdate: (d) {
                  if (widget.onMoveImage != null) {
                    widget.onMoveImage!(img.id, d.delta);
                  } else {
                    widget.onUpdateImage(
                      img.copyWith(
                        x: img.x + d.delta.dx,
                        y: img.y + d.delta.dy,
                      ),
                      recordUndo: false,
                    );
                  }
                },
                onPanEnd: (_) =>
                    widget.onElementInteractionChanged?.call(false),
                onPanCancel: () =>
                    widget.onElementInteractionChanged?.call(false),
                child: _miniIcon(
                  Icons.open_with_rounded,
                  'Drag to move image',
                  null,
                  color: const Color(0xFF4F46E5),
                ),
              ),
              _miniIcon(Icons.opacity_rounded, 'Toggle 50% opacity', () {
                widget.onEditBegin();
                widget.onUpdateImage(
                  img.copyWith(opacity: img.opacity > 0.7 ? 0.5 : 1.0),
                  recordUndo: false,
                );
              }),
              _miniIcon(
                Icons.delete_outline_rounded,
                'Delete image',
                () => widget.onDeleteImage(img.id),
                color: Colors.red,
              ),
            ],
          ),
          _resizeHandle(
            left: (img.x + img.width - 14).clamp(
              0.0,
              math.max(0.0, widget.page.width - 28),
            ),
            top: (img.y + img.height - 14).clamp(
              0.0,
              math.max(0.0, widget.page.height - 28),
            ),
            onPanStart: widget.onEditBegin,
            onDrag: (delta) {
              if (widget.onResizeImage != null) {
                widget.onResizeImage!(img.id, delta);
              } else {
                widget.onUpdateImage(
                  img.copyWith(
                    width: (img.width + delta.dx).clamp(
                      48.0,
                      widget.page.width,
                    ),
                    height: (img.height + delta.dy).clamp(
                      48.0,
                      widget.page.height,
                    ),
                  ),
                  recordUndo: false,
                );
              }
            },
          ),
        ];
      }
    }

    // Selected TextBox controls
    for (final tb in widget.page.textBoxes) {
      if (tb.id == selId) {
        final canCorrectCase =
            tb.isConvertedText && RegExp('[A-Za-z]').hasMatch(tb.text);
        return [
          _actionChip(
            top: _chipTopFor(tb.y, tb.height),
            left: _chipLeftFor(tb.x, tb.isConvertedText ? 220 : 190),
            children: [
              if (canCorrectCase)
                _miniIcon(
                  Icons.text_fields,
                  'Correct capitalization',
                  () async {
                    final corrected = await showCapitalizationDialog(context, tb.text);
                    if (!mounted || corrected == null || corrected == tb.text ||
                        !widget.page.textBoxes.contains(tb)) {
                      return;
                    }
                    widget.onUpdateTextBox(tb.copyWith(text: corrected), recordUndo: true);
                  },
                ),
              if (tb.originalInk.isNotEmpty && widget.onRestoreInk != null)
                _miniIcon(
                  Icons.restore_rounded,
                  'Restore original ink',
                  () => widget.onRestoreInk!(tb),
                ),
              _miniIcon(
                Icons.edit_rounded,
                'Edit text',
                () => _openTextEditor(context, tb),
              ),
              _miniIcon(Icons.format_bold_rounded, 'Bold', () {
                widget.onEditBegin();
                widget.onUpdateTextBox(
                  tb.copyWith(bold: !tb.bold),
                  recordUndo: false,
                );
              }, active: tb.bold),
              _miniIcon(Icons.text_increase_rounded, 'Larger text', () {
                widget.onEditBegin();
                widget.onUpdateTextBox(
                  tb.copyWith(fontSize: (tb.fontSize + 2).clamp(10.0, 56.0)),
                  recordUndo: false,
                );
              }),
              _miniIcon(Icons.text_decrease_rounded, 'Smaller text', () {
                widget.onEditBegin();
                widget.onUpdateTextBox(
                  tb.copyWith(fontSize: (tb.fontSize - 2).clamp(10.0, 56.0)),
                  recordUndo: false,
                );
              }),
              _miniIcon(
                Icons.delete_outline_rounded,
                'Delete text box',
                () => widget.onDeleteTextBox(tb.id),
                color: Colors.red,
              ),
            ],
          ),
          _resizeHandle(
            left: (tb.x + tb.width - 14).clamp(
              0.0,
              math.max(0.0, widget.page.width - 28),
            ),
            top: (tb.y + tb.height - 14).clamp(
              0.0,
              math.max(0.0, widget.page.height - 28),
            ),
            onPanStart: widget.onEditBegin,
            onDrag: (delta) {
              if (widget.onResizeTextBox != null) {
                widget.onResizeTextBox!(tb.id, delta);
              } else {
                widget.onUpdateTextBox(
                  tb.copyWith(
                    width: (tb.width + delta.dx).clamp(80.0, widget.page.width),
                    height: (tb.height + delta.dy).clamp(
                      40.0,
                      widget.page.height,
                    ),
                  ),
                  recordUndo: false,
                );
              }
            },
          ),
        ];
      }
    }

    // Selected StickyNote controls
    for (final sn in widget.page.stickyNotes) {
      if (sn.id == selId) {
        final h = sn.minimized ? 44.0 : sn.height;
        return [
          if (widget.part == PageElementsLayerPart.overInk)
            Positioned(
              left: sn.x,
              top: sn.y,
              width: sn.width,
              height: h,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: const Color(0xFF4F46E5),
                      width: 2.2,
                    ),
                  ),
                ),
              ),
            ),
          _actionChip(
            top: _chipTopFor(sn.y, h),
            left: _chipLeftFor(sn.x, 210),
            children: [
              _miniIcon(
                Icons.edit_rounded,
                'Edit sticky note',
                () => PageElementsLayer.openStickyEditorDialog(
                  context,
                  stickyNote: sn,
                  onEditBegin: widget.onEditBegin,
                  onUpdateStickyNote: widget.onUpdateStickyNote,
                ),
              ),
              for (final c in StickyColor.values)
                GestureDetector(
                  onTap: () {
                    widget.onEditBegin();
                    widget.onUpdateStickyNote(
                      sn.copyWith(color: c),
                      recordUndo: false,
                    );
                  },
                  child: Container(
                    width: 18,
                    height: 18,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: c.fill,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: sn.color == c ? Colors.black : c.border,
                        width: sn.color == c ? 2 : 1,
                      ),
                    ),
                  ),
                ),
              _miniIcon(
                Icons.delete_outline_rounded,
                'Delete sticky note',
                () => widget.onDeleteStickyNote(sn.id),
                color: Colors.red,
              ),
            ],
          ),
          if (!sn.minimized)
            _resizeHandle(
              left: (sn.x + sn.width - 14).clamp(
                0.0,
                math.max(0.0, widget.page.width - 28),
              ),
              top: (sn.y + sn.height - 14).clamp(
                0.0,
                math.max(0.0, widget.page.height - 28),
              ),
              onPanStart: widget.onEditBegin,
              onDrag: (delta) {
                if (widget.onResizeStickyNote != null) {
                  widget.onResizeStickyNote!(sn.id, delta);
                } else {
                  widget.onUpdateStickyNote(
                    sn.copyWith(
                      width: (sn.width + delta.dx).clamp(
                        120.0,
                        widget.page.width,
                      ),
                      height: (sn.height + delta.dy).clamp(
                        90.0,
                        widget.page.height,
                      ),
                    ),
                    recordUndo: false,
                  );
                }
              },
            ),
        ];
      }
    }

    // Selected transformed-ink conversion controls
    for (final conv in widget.page.conversions) {
      if (conv.selectionId == selId) {
        final bounds = conv.boundsIn(widget.page.strokes);
        if (bounds == null) continue;
        return [
          _actionChip(
            top: _chipTopFor(bounds.top, bounds.height),
            left: _chipLeftFor(bounds.left, conv.caseStyle == null ? 90 : 130),
            children: [
              if (conv.caseStyle != null && widget.onCorrectCase != null)
                _miniIcon(
                  Icons.text_fields,
                  'Correct capitalization',
                  () => widget.onCorrectCase!(conv),
                ),
              if (widget.onRestoreConversion != null)
                _miniIcon(
                  Icons.restore_rounded,
                  'Restore original ink',
                  () => widget.onRestoreConversion!(conv),
                ),
              if (widget.onDeleteConversion != null)
                _miniIcon(
                  Icons.delete_outline_rounded,
                  'Delete transformed text',
                  () => widget.onDeleteConversion!(conv),
                  color: Colors.red,
                ),
            ],
          ),
        ];
      }
    }

    // Selected RecallTape controls
    if (!widget.studyMode) {
      for (final tape in widget.page.tapes) {
        if (tape.id == selId) {
          return [
            _actionChip(
              top: _chipTopFor(tape.y, tape.height),
              left: _chipLeftFor(tape.x, 90),
              children: [
                _miniIcon(
                  tape.revealed
                      ? Icons.visibility_off_rounded
                      : Icons.visibility_rounded,
                  tape.revealed ? 'Hide answer' : 'Peek answer',
                  () => widget.onToggleTapeReveal(tape.id),
                ),
                _miniIcon(
                  Icons.delete_outline_rounded,
                  'Remove tape',
                  () => widget.onDeleteTape(tape.id),
                  color: Colors.red,
                ),
              ],
            ),
            _resizeHandle(
              left: (tape.x + tape.width - 14).clamp(
                0.0,
                math.max(0.0, widget.page.width - 28),
              ),
              top: (tape.y + tape.height - 14).clamp(
                0.0,
                math.max(0.0, widget.page.height - 28),
              ),
              onPanStart: widget.onEditBegin,
              onDrag: (delta) {
                if (widget.onResizeTape != null) {
                  widget.onResizeTape!(tape.id, delta);
                } else {
                  widget.onUpdateTape(
                    tape.copyWith(
                      width: (tape.width + delta.dx).clamp(
                        36.0,
                        widget.page.width,
                      ),
                      height: (tape.height + delta.dy).clamp(
                        18.0,
                        widget.page.height,
                      ),
                    ),
                    recordUndo: false,
                  );
                }
              },
            ),
          ];
        }
      }
    }

    return const [];
  }

  double _chipTopFor(double y, double height) {
    if (y >= 44) return y - 40;
    return (y + height + 6).clamp(4.0, math.max(4.0, widget.page.height - 40));
  }

  double _chipLeftFor(double x, double approxWidth) {
    return x.clamp(4.0, math.max(4.0, widget.page.width - approxWidth));
  }

  Widget _actionChip({
    required double top,
    required double left,
    required List<Widget> children,
  }) {
    return Positioned(
      top: top,
      left: left,
      child: Material(
        elevation: 5,
        borderRadius: BorderRadius.circular(20),
        color: Colors.white,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }

  Widget _miniIcon(
    IconData icon,
    String tooltip,
    VoidCallback? onTap, {
    Color? color,
    bool active = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(5),
          decoration: active
              ? BoxDecoration(
                  color: const Color(0xFF4F46E5).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                )
              : null,
          child: Icon(icon, size: 19, color: color ?? const Color(0xFF1E293B)),
        ),
      ),
    );
  }

  Widget _resizeHandle({
    required double left,
    required double top,
    required VoidCallback onPanStart,
    required void Function(Offset delta) onDrag,
  }) {
    return Positioned(
      left: left,
      top: top,
      width: 28,
      height: 28,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) {
          widget.onElementInteractionChanged?.call(true);
          onPanStart();
        },
        onPanUpdate: (d) => onDrag(d.delta),
        onPanEnd: (_) => widget.onElementInteractionChanged?.call(false),
        onPanCancel: () => widget.onElementInteractionChanged?.call(false),
        child: Center(
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: const Color(0xFF4F46E5),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.24),
                  blurRadius: 4,
                ),
              ],
            ),
            child: const Icon(
              Icons.open_in_full_rounded,
              size: 12,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openTextEditor(BuildContext context, TextElement tb) async {
    var draft = tb.text;
    var fontSize = tb.fontSize;
    var bold = tb.bold;
    var italic = tb.italic;
    var align = tb.align;
    var textColor = tb.colorValue;
    var bgColor = tb.bgColorValue;

    const palette = [
      0xFF1A1D24,
      0xFF2563EB,
      0xFFDC2626,
      0xFF059669,
      0xFF7C3AED,
      0xFFF59E0B,
      0xFFFFFFFF,
    ];

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Edit Text Box'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    initialValue: draft,
                    onChanged: (v) => draft = v,
                    autofocus: true,
                    maxLines: 6,
                    style: TextStyle(
                      fontFamily: tb.fontFamily,
                      fontFamilyFallback: const ['NotoMyanmar'],
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Type your notes here...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      IconButton.filledTonal(
                        isSelected: bold,
                        onPressed: () => setS(() => bold = !bold),
                        icon: const Icon(Icons.format_bold_rounded),
                      ),
                      IconButton.filledTonal(
                        isSelected: italic,
                        onPressed: () => setS(() => italic = !italic),
                        icon: const Icon(Icons.format_italic_rounded),
                      ),
                      SegmentedButton<TextBoxAlign>(
                        segments: const [
                          ButtonSegment(
                            value: TextBoxAlign.left,
                            icon: Icon(
                              Icons.format_align_left_rounded,
                              size: 18,
                            ),
                          ),
                          ButtonSegment(
                            value: TextBoxAlign.center,
                            icon: Icon(
                              Icons.format_align_center_rounded,
                              size: 18,
                            ),
                          ),
                          ButtonSegment(
                            value: TextBoxAlign.right,
                            icon: Icon(
                              Icons.format_align_right_rounded,
                              size: 18,
                            ),
                          ),
                        ],
                        selected: {align},
                        onSelectionChanged: (v) => setS(() => align = v.first),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Text('Size:'),
                      Expanded(
                        child: Slider(
                          value: fontSize.clamp(10.0, 56.0),
                          min: 10,
                          max: 56,
                          divisions: 23,
                          label: fontSize.round().toString(),
                          onChanged: (v) => setS(() => fontSize = v),
                        ),
                      ),
                      Text('${fontSize.round()}'),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Text Color',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in palette)
                        GestureDetector(
                          onTap: () => setS(() => textColor = c),
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: Color(c),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: textColor == c
                                    ? const Color(0xFF4F46E5)
                                    : Colors.grey.shade400,
                                width: textColor == c ? 3 : 1,
                              ),
                            ),
                          ),
                        ),
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: CircleAvatar(
                          backgroundColor: Color(textColor),
                          radius: 8,
                        ),
                        label: const Text('Custom...'),
                        onPressed: () async {
                          final picked = await showFullColorPickerDialog(
                            ctx,
                            initialColor: textColor,
                            recentColors: widget.recentColors,
                            title: 'Text Color',
                          );
                          if (picked != null && ctx.mounted) {
                            setS(() => textColor = picked);
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text(
                        'Box Fill:',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      ChoiceChip(
                        label: const Text('None'),
                        selected: bgColor == null,
                        onSelected: (_) => setS(() => bgColor = null),
                      ),
                      ChoiceChip(
                        label: const Text('Soft Card'),
                        selected: bgColor == 0xCCFFFFFF,
                        onSelected: (_) => setS(() => bgColor = 0xCCFFFFFF),
                      ),
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: const Text('Custom Fill...'),
                        onPressed: () async {
                          final picked = await showFullColorPickerDialog(
                            ctx,
                            initialColor: bgColor ?? 0xFFFFFFFF,
                            recentColors: widget.recentColors,
                            title: 'Text Box Fill Color',
                          );
                          if (picked != null && ctx.mounted) {
                            setS(() => bgColor = picked);
                          }
                        },
                      ),
                    ],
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
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (mounted && saved == true) {
      widget.onEditBegin();
      widget.onUpdateTextBox(
        tb.copyWith(
          text: draft,
          fontSize: fontSize,
          bold: bold,
          italic: italic,
          align: align,
          colorValue: textColor,
          bgColorValue: bgColor,
          clearBg: bgColor == null,
        ),
        recordUndo: false,
      );
    }
  }
}
