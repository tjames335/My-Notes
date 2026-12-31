import 'package:flutter/material.dart';

import '../../models/app_settings.dart';
import '../../models/enums.dart';
import '../../services/handwriting_beautifier.dart';
import 'color_picker_dialog.dart';

class EditorToolDock extends StatelessWidget {
  const EditorToolDock({
    super.key,
    required this.activeTool,
    required this.activeColor,
    required this.activeWidth,
    required this.activeOpacity,
    required this.activeShapeKind,
    required this.presets,
    required this.activePresetIndex,
    required this.shapeHoldSnap,
    this.liveHandwritingStyle,
    this.onOpenLiveHandwritingFormat,
    this.recentColors = const [],
    required this.onSelectTool,
    required this.onSelectPreset,
    required this.onSelectColor,
    required this.onChangeWidth,
    this.onChangeOpacity,
    required this.onChangeShapeKind,
    required this.onToggleShapeHoldSnap,
    required this.onInsertImage,
    required this.onClearCurrentPage,
  });

  final PenToolType activeTool;
  final int activeColor;
  final double activeWidth;
  final double activeOpacity;
  final ShapeKind activeShapeKind;
  final List<PenPresetSlot> presets;
  final int? activePresetIndex;
  final bool shapeHoldSnap;
  final HandwritingFormatStyle? liveHandwritingStyle;
  final VoidCallback? onOpenLiveHandwritingFormat;
  final List<int> recentColors;
  final void Function(PenToolType tool) onSelectTool;
  final void Function(int index) onSelectPreset;
  final void Function(int colorValue) onSelectColor;
  final void Function(double width) onChangeWidth;
  final void Function(double opacity)? onChangeOpacity;
  final void Function(ShapeKind kind) onChangeShapeKind;
  final VoidCallback onToggleShapeHoldSnap;
  final VoidCallback onInsertImage;
  final VoidCallback onClearCurrentPage;

  static const quickColors = [
    0xFF1A1D24,
    0xFF2563EB,
    0xFFDC2626,
    0xFF059669,
    0xFF7C3AED,
    0xFFF59E0B,
    0xFFFACC15,
    0xFFEC4899,
    0xFFFFFFFF,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            // Quick Favorite Pen Slots
            for (int i = 0; i < presets.length; i++)
              _buildPresetButton(context, i, presets[i]),
            _vDivider(theme),

            // Pen / Brush Tools
            _toolBtn(
              context,
              PenToolType.ballpoint,
              Icons.edit_rounded,
              'Ballpoint Pen',
            ),
            _toolBtn(
              context,
              PenToolType.fountain,
              Icons.draw_rounded,
              'Fountain Pen (Pressure)',
            ),
            _toolBtn(
              context,
              PenToolType.brush,
              Icons.brush_rounded,
              'Calligraphy Brush',
            ),
            _toolBtn(
              context,
              PenToolType.pencil,
              Icons.create_outlined,
              'Pencil',
            ),
            _toolBtn(
              context,
              PenToolType.highlighter,
              Icons.border_color_rounded,
              'Highlighter',
            ),
            _toolBtn(
              context,
              PenToolType.laser,
              Icons.flare_rounded,
              'Laser Pointer',
            ),
            _vDivider(theme),

            // Erasers
            _toolBtn(
              context,
              PenToolType.eraserStroke,
              Icons.auto_fix_high_rounded,
              'Stroke Eraser',
            ),
            _toolBtn(
              context,
              PenToolType.eraserPartial,
              Icons.cleaning_services_rounded,
              'Precision Eraser',
            ),
            Tooltip(
              message: 'Clear Current Page',
              child: IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.layers_clear_rounded, size: 20),
                onPressed: onClearCurrentPage,
              ),
            ),
            _vDivider(theme),

            // Selection & Rich Elements
            _toolBtn(
              context,
              PenToolType.lasso,
              Icons.gesture_rounded,
              'Lasso Select',
            ),
            _toolBtn(
              context,
              PenToolType.text,
              Icons.text_fields_rounded,
              'Text Box',
            ),
            _toolBtn(
              context,
              PenToolType.stickyNote,
              Icons.sticky_note_2_outlined,
              'Sticky Note',
            ),
            _buildShapeMenu(context),
            _toolBtn(
              context,
              PenToolType.tape,
              Icons.visibility_off_rounded,
              'Active Recall Tape',
            ),
            Tooltip(
              message: 'Insert Image / Photo',
              child: IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: onInsertImage,
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 21),
              ),
            ),
            _toolBtn(
              context,
              PenToolType.pan,
              Icons.pan_tool_outlined,
              'Hand / Pan & Select',
            ),
            _vDivider(theme),

            // Color Palette & Width Popover
            for (final c in quickColors.take(6))
              GestureDetector(
                onTap: () => onSelectColor(c),
                child: Container(
                  width: 24,
                  height: 24,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: activeColor == c
                          ? theme.colorScheme.primary
                          : Colors.grey.shade400,
                      width: activeColor == c ? 2.6 : 1.0,
                    ),
                  ),
                ),
              ),
            Tooltip(
              message: 'Pick Any Color (Spectrum / RGB / Hex)',
              child: GestureDetector(
                onTap: () => _openFullColorPicker(context),
                child: Container(
                  width: 26,
                  height: 26,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const SweepGradient(
                      colors: [
                        Colors.red,
                        Colors.yellow,
                        Colors.green,
                        Colors.cyan,
                        Colors.blue,
                        Colors.purple,
                        Colors.red,
                      ],
                    ),
                    border: Border.all(
                      color: !quickColors.take(6).contains(activeColor)
                          ? theme.colorScheme.primary
                          : theme.colorScheme.outlineVariant,
                      width: !quickColors.take(6).contains(activeColor)
                          ? 2.4
                          : 1.0,
                    ),
                  ),
                  child: const Icon(
                    Icons.colorize_rounded,
                    size: 14,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            _buildStrokeAndColorPopover(context),
            const SizedBox(width: 4),
            FilterChip(
              visualDensity: VisualDensity.compact,
              label: Text(
                liveHandwritingStyle == null ? 'Hold Snap' : 'Hold Snap paused',
                style: const TextStyle(fontSize: 12),
              ),
              tooltip: liveHandwritingStyle == null
                  ? 'Draw a shape, then hold the tip down for 1.2 seconds.'
                  : 'Turn off Live Format to use Hold Snap.',
              selected: liveHandwritingStyle == null && shapeHoldSnap,
              onSelected: liveHandwritingStyle == null
                  ? (_) => onToggleShapeHoldSnap()
                  : null,
            ),
            if (onOpenLiveHandwritingFormat != null) ...[
              const SizedBox(width: 6),
              FilterChip(
                visualDensity: VisualDensity.compact,
                avatar: Icon(
                  Icons.auto_fix_high_rounded,
                  size: 15,
                  color: liveHandwritingStyle != null
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                ),
                label: Text(
                  liveHandwritingStyle == null
                      ? 'Live Format'
                      : liveHandwritingStyle!.label,
                  style: const TextStyle(fontSize: 12),
                ),
                selected: liveHandwritingStyle != null,
                onSelected: (_) => onOpenLiveHandwritingFormat!(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPresetButton(
    BuildContext context,
    int index,
    PenPresetSlot slot,
  ) {
    final selected = activePresetIndex == index;
    final theme = Theme.of(context);
    return Tooltip(
      message: '${slot.tool.label} (${slot.width.toStringAsFixed(0)}px)',
      child: GestureDetector(
        onTap: () => onSelectPreset(index),
        child: Container(
          width: 34,
          height: 34,
          margin: const EdgeInsets.symmetric(horizontal: 2.5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected
                ? theme.colorScheme.primaryContainer
                : theme.colorScheme.surface,
            border: Border.all(
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outlineVariant,
              width: selected ? 2.2 : 1,
            ),
          ),
          child: Center(
            child: Container(
              width: (slot.width * 0.7).clamp(8.0, 20.0),
              height: (slot.width * 0.7).clamp(8.0, 20.0),
              decoration: BoxDecoration(
                color: Color(slot.colorValue).withValues(alpha: slot.opacity),
                shape: slot.tool == PenToolType.highlighter
                    ? BoxShape.rectangle
                    : BoxShape.circle,
                borderRadius: slot.tool == PenToolType.highlighter
                    ? BorderRadius.circular(3)
                    : null,
                border: Border.all(color: Colors.black26, width: 0.6),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolBtn(
    BuildContext context,
    PenToolType tool,
    IconData icon,
    String tooltip,
  ) {
    final selected = activeTool == tool;
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: IconButton(
        visualDensity: VisualDensity.compact,
        isSelected: selected,
        style: IconButton.styleFrom(
          backgroundColor:
              selected ? theme.colorScheme.primaryContainer : null,
          foregroundColor: selected
              ? theme.colorScheme.onPrimaryContainer
              : theme.colorScheme.onSurfaceVariant,
        ),
        onPressed: () => onSelectTool(tool),
        icon: Icon(icon, size: 20),
      ),
    );
  }

  Widget _buildShapeMenu(BuildContext context) {
    final selected = activeTool == PenToolType.shape;
    final theme = Theme.of(context);
    return PopupMenuButton<ShapeKind>(
      tooltip: 'Shapes (${activeShapeKind.label})',
      onSelected: (kind) {
        onChangeShapeKind(kind);
        onSelectTool(PenToolType.shape);
      },
      itemBuilder: (_) => ShapeKind.values.map((k) {
        return CheckedPopupMenuItem(
          value: k,
          checked: selected && activeShapeKind == k,
          child: Text(k.label),
        );
      }).toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? theme.colorScheme.primaryContainer : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.category_outlined,
              size: 20,
              color: selected
                  ? theme.colorScheme.onPrimaryContainer
                  : theme.colorScheme.onSurfaceVariant,
            ),
            const Icon(Icons.arrow_drop_down, size: 16),
          ],
        ),
      ),
    );
  }

  Future<void> _openFullColorPicker(BuildContext context) async {
    final picked = await showFullColorPickerDialog(
      context,
      initialColor: activeColor,
      recentColors: recentColors,
      title: 'Writing & Ink Color',
    );
    if (picked != null) {
      onSelectColor(picked);
    }
  }

  Widget _buildStrokeAndColorPopover(BuildContext context) {
    final allQuick = <int>{...quickColors, ...recentColors}.toList();
    var localWidth = activeWidth.clamp(1.0, 42.0);
    var localOpacity = activeOpacity.clamp(0.1, 1.0);
    return PopupMenuButton<void>(
      tooltip: 'More Colors, Opacity & Stroke Width',
      itemBuilder: (ctx) => [
        PopupMenuItem(
          enabled: false,
          child: StatefulBuilder(
            builder: (ctx, setS) => SizedBox(
              width: 270,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Stroke Width (${localWidth.toStringAsFixed(1)} px)',
                    style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  Slider(
                    value: localWidth,
                    min: 1.0,
                    max: 42.0,
                    onChanged: (v) {
                      setS(() => localWidth = v);
                      onChangeWidth(v);
                    },
                  ),
                  if (onChangeOpacity != null) ...[
                    Text(
                      'Opacity (${(localOpacity * 100).round()}%)',
                      style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    Slider(
                      value: localOpacity,
                      min: 0.1,
                      max: 1.0,
                      onChanged: (v) {
                        setS(() => localOpacity = v);
                        onChangeOpacity!(v);
                      },
                    ),
                  ],
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in allQuick)
                        GestureDetector(
                          onTap: () {
                            onSelectColor(c);
                            Navigator.pop(ctx);
                          },
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: Color(c),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: activeColor == c
                                    ? Theme.of(ctx).colorScheme.primary
                                    : Colors.grey.shade400,
                                width: activeColor == c ? 3 : 1,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _openFullColorPicker(context);
                      },
                      icon: const Icon(Icons.palette_outlined, size: 18),
                      label: const Text('Custom Color Picker...'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: Color(activeColor).withValues(alpha: activeOpacity),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.black26),
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '${activeWidth.round()}px',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  Widget _vDivider(ThemeData theme) {
    return Container(
      height: 24,
      width: 1,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
    );
  }
}
