import 'package:flutter/material.dart';

import '../../models/enums.dart';
import '../../models/ink_models.dart';
import '../../services/handwriting_beautifier.dart';
import '../ink_canvas_painter.dart';

Future<HandwritingFormatStyle?> showLiveHandwritingFormatDialog(
  BuildContext context, {
  required HandwritingFormatStyle? currentStyle,
  Future<void> Function()? onResetCase,
  required bool protection,
  required ValueChanged<bool> onProtectionChanged,
  required int previewColorValue,
  required PaperColorPreset paperColor,
}) async {
  // Sentinel wrapper distinguishes explicit "Turn Off" from dialog dismissal.
  final result = await showDialog<_FormatDialogChoice>(
    context: context,
    builder: (_) => _LiveHandwritingFormatDialog(
      currentStyle: currentStyle,
      onResetCase: onResetCase,
      protection: protection,
      previewColorValue: previewColorValue,
      paperColor: paperColor,
    ),
  );
  if (result == null) return currentStyle;
  if (result.protection != protection) onProtectionChanged(result.protection);
  return result.style;
}

class _FormatDialogChoice {
  const _FormatDialogChoice(this.style, this.protection);
  final bool protection;
  final HandwritingFormatStyle? style;
}

class _LiveHandwritingFormatDialog extends StatefulWidget {
  const _LiveHandwritingFormatDialog({
    required this.currentStyle,
    this.onResetCase,
    required this.protection,
    required this.previewColorValue,
    required this.paperColor,
  });

  final HandwritingFormatStyle? currentStyle;
  final Future<void> Function()? onResetCase;
  final bool protection;
  final int previewColorValue;
  final PaperColorPreset paperColor;

  @override
  State<_LiveHandwritingFormatDialog> createState() =>
      _LiveHandwritingFormatDialogState();
}

class _LiveHandwritingFormatDialogState
    extends State<_LiveHandwritingFormatDialog> {
  static const _handwritingStyles = [
    HandwritingFormatStyle.neatPrint,
    HandwritingFormatStyle.cleanCursive,
    HandwritingFormatStyle.elegantItalic,
    HandwritingFormatStyle.calligraphyBrush,
    HandwritingFormatStyle.architecturalCaps,
  ];

  late bool _protection = widget.protection;
  HandwritingFormatStyle? _selected;
  HandwritingFormatStyle _english = HandwritingFormatStyle.cleanCursive;
  String? _resetStatus;

  Future<void> _resetCase() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear learned capitalization?'),
        content: const Text(
          'This removes learned letter shapes and word capitalization from this device. Your notes and handwriting will stay unchanged.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.onResetCase!();
      if (mounted) {
        setState(() => _resetStatus = 'Learned capitalization cleared.');
      }
    } catch (_) {
      if (mounted) {
        setState(
            () => _resetStatus = 'Could not clear learned capitalization. Try again.',
        );
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _selected = widget.currentStyle;
    if (_selected != null && _selected!.languageCode == 'en') {
      _english = _selected!;
    }
  }

  List<InkStroke> _buildPreviewStrokes(HandwritingFormatStyle style) {
    int counter = 0;
    return HandwritingBeautifier.synthesizeText(
      text: 'Hello Notes 123',
      targetBounds: const Rect.fromLTWH(16, 14, 340, 40),
      style: style,
      colorValue: widget.previewColorValue,
      baseWidth: 3.0,
      maxPageWidth: 420,
      nextId: () => 'live_prev_${counter++}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeStyle = _selected;
    final auto = activeStyle == HandwritingFormatStyle.automatic;
    final english = activeStyle == null || activeStyle.languageCode == 'en';
    final previewStrokes = activeStyle == null || !english
        ? const <InkStroke>[]
        : _buildPreviewStrokes(activeStyle);

    return AlertDialog(
      scrollable: true,
      title: const Row(
        children: [
          Icon(Icons.auto_fix_high_rounded),
          SizedBox(width: 8),
          Expanded(child: Text('Live Handwriting Transform')),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Pause for 2 seconds to convert. First use may require a model download. Undo restores the ink.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Text('Handwriting language', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('English'),
                    selected: english,
                    onSelected: (_) => setState(() {
                      if (!english || activeStyle == null) _selected = _english;
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('Burmese'),
                    selected: activeStyle == HandwritingFormatStyle.burmese,
                    onSelected: (_) => setState(() {
                      if (english && activeStyle != null) {
                        _english = activeStyle;
                      }
                      _selected = HandwritingFormatStyle.burmese;
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('Auto (English + Burmese)'),
                    selected: auto,
                    onSelected: (_) => setState(() {
                      if (english && activeStyle != null) {
                        _english = activeStyle;
                      }
                      _selected = HandwritingFormatStyle.automatic;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Smart Ink Protection'),
                value: _protection,
                onChanged: (v) => setState(() => _protection = v),
                subtitle: Text(
                  _protection
                      ? 'Use both language models. Keep other languages as ink and review uncertain readings.'
                      : 'Fewer checks. Drawings or symbols may turn into text.',
                ),
              ),
              if (english)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Off (Natural)'),
                      selected: activeStyle == null,
                      onSelected: (_) => setState(() => _selected = null),
                    ),
                    for (final s in _handwritingStyles)
                      ChoiceChip(
                        label: Text(s.label),
                        selected: activeStyle == s,
                        onSelected: (_) => setState(() => _selected = s),
                      ),
                  ],
                ),
              const SizedBox(height: 10),
              Text(
                activeStyle == null
                    ? 'Natural freehand ink without live transformation.'
                    : activeStyle.description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (activeStyle != null) ...[
                const SizedBox(height: 12),
                Text(
                  'Sample Preview',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  height: 82,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: widget.paperColor.background,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: !english
                        ? Center(
                            child: Text(
                              auto ? 'Notes မြန်မာစာ' : 'မြန်မာစာ',
                              style: TextStyle(
                                fontFamily: 'NotoMyanmar',
                                fontSize: 26,
                                color: Color(widget.previewColorValue),
                              ),
                            ),
                          )
                        : CustomPaint(
                            painter: InkCanvasPainter(
                              strokes: previewStrokes,
                              shapes: const [],
                            ),
                          ),
                  ),
                ),
              ],
              if (widget.onResetCase != null && (english || auto)) ...[
                const SizedBox(height: 12),
                Text(
                  'English and Auto share learned letter shapes and word capitalization on this device. Select converted text with the hand tool to correct capitalization.',
                  style: theme.textTheme.bodySmall,
                ),
                TextButton(
                  onPressed: _resetCase,
                  child: const Text('Clear learned capitalization'),
                ),
                if (_resetStatus != null) Text(_resetStatus!),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            _FormatDialogChoice(_selected, _protection),
          ),
          child: Text(
            activeStyle == null ? 'Turn Off' : 'Enable ${activeStyle.label}',
          ),
        ),
      ],
    );
  }
}
