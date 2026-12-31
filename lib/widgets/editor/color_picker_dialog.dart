import 'package:flutter/material.dart';

/// Full-spectrum HSV + RGB + Hex + Swatch color picker supporting any 24-bit color.
Future<int?> showFullColorPickerDialog(
  BuildContext context, {
  required int initialColor,
  List<int> recentColors = const [],
  String title = 'Pick Any Color',
}) async {
  return showDialog<int>(
    context: context,
    builder: (_) => _FullColorPickerDialog(
      initialColor: initialColor,
      recentColors: recentColors,
      title: title,
    ),
  );
}

class _FullColorPickerDialog extends StatefulWidget {
  const _FullColorPickerDialog({
    required this.initialColor,
    required this.recentColors,
    required this.title,
  });

  final int initialColor;
  final List<int> recentColors;
  final String title;

  @override
  State<_FullColorPickerDialog> createState() => _FullColorPickerDialogState();
}

class _FullColorPickerDialogState extends State<_FullColorPickerDialog> {
  late HSVColor _hsv;
  late TextEditingController _hexCtrl;
  bool _updatingFromHex = false;

  static const List<int> _paletteColors = [
    // Neutrals
    0xFF000000, 0xFF1A1D24, 0xFF475569, 0xFF94A3B8, 0xFFE2E8F0, 0xFFFFFFFF,
    // Reds & Pinks
    0xFF7F1D1D, 0xFFDC2626, 0xFFEF4444, 0xFFF87171, 0xFFEC4899, 0xFFF472B6,
    // Oranges & Browns
    0xFF7C2D12, 0xFFEA580C, 0xFFF97316, 0xFFFB923C, 0xFF92400E, 0xFFD97706,
    // Yellows & Golds
    0xFFF59E0B, 0xFFFACC15, 0xFFFDE047, 0xFFFEF08A, 0xFFA3E635, 0xFF84CC16,
    // Greens & Teals
    0xFF14532D, 0xFF059669, 0xFF10B981, 0xFF34D399, 0xFF0D9488, 0xFF14B8A6,
    // Cyans & Blues
    0xFF0284C7, 0xFF0EA5E9, 0xFF38BDF8, 0xFF2563EB, 0xFF1D4ED8, 0xFF1E3A8A,
    // Indigos & Purples
    0xFF4F46E5, 0xFF6366F1, 0xFF7C3AED, 0xFF9333EA, 0xFFA855F7, 0xFFC084FC,
  ];

  @override
  void initState() {
    super.initState();
    final c = Color(widget.initialColor).withAlpha(0xFF);
    _hsv = HSVColor.fromColor(c);
    _hexCtrl = TextEditingController(text: _formatHex(c));
  }

  @override
  void dispose() {
    _hexCtrl.dispose();
    super.dispose();
  }

  Color get _currentColor => _hsv.toColor().withAlpha(0xFF);

  String _formatHex(Color c) {
    final rgb = c.toARGB32() & 0x00FFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  void _setColor(Color c) {
    setState(() {
      _hsv = HSVColor.fromColor(c.withAlpha(0xFF));
      if (!_updatingFromHex) {
        _hexCtrl.text = _formatHex(_currentColor);
      }
    });
  }

  void _setHsv(HSVColor next) {
    setState(() {
      _hsv = next;
      if (!_updatingFromHex) {
        _hexCtrl.text = _formatHex(_currentColor);
      }
    });
  }

  void _onHexChanged(String raw) {
    final trimmed = raw.trim();
    final cleaned = trimmed.startsWith('#') ? trimmed.substring(1) : trimmed;
    if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(cleaned)) {
      final parsed = int.parse(cleaned, radix: 16);
      _updatingFromHex = true;
      _setColor(Color(0xFF000000 | parsed));
      _updatingFromHex = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = _currentColor;
    final r = (c.r * 255).round();
    final g = (c.g * 255).round();
    final b = (c.b * 255).round();

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 390,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 2D Saturation / Value Spectrum Box
              _SaturationValueBox(
                hsv: _hsv,
                onChanged: _setHsv,
              ),
              const SizedBox(height: 12),

              // Hue Spectrum Bar
              _HueSliderBar(
                hue: _hsv.hue,
                onChanged: (h) => _setHsv(_hsv.withHue(h)),
              ),
              const SizedBox(height: 12),

              // Preview swatch + Hex input
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: c,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: theme.colorScheme.outline,
                        width: 1.4,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _hexCtrl,
                      onChanged: _onHexChanged,
                      decoration: const InputDecoration(
                        labelText: 'Hex Color (#RRGGBB)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // RGB Precision Sliders
              _rgbRow('R', r, Colors.red, (val) {
                _setColor(Color.fromARGB(255, val, g, b));
              }),
              _rgbRow('G', g, Colors.green, (val) {
                _setColor(Color.fromARGB(255, r, val, b));
              }),
              _rgbRow('B', b, Colors.blue, (val) {
                _setColor(Color.fromARGB(255, r, g, val));
              }),

              if (widget.recentColors.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Recent Colors',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: widget.recentColors.map((val) {
                    return _swatchCircle(
                      val,
                      selected: (c.toARGB32() & 0x00FFFFFF) == (val & 0x00FFFFFF),
                      onTap: () => _setColor(Color(0xFF000000 | val)),
                      theme: theme,
                    );
                  }).toList(),
                ),
              ],

              const SizedBox(height: 10),
              Text(
                'Palette',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _paletteColors.map((val) {
                  return _swatchCircle(
                    val,
                    selected: (c.toARGB32() & 0x00FFFFFF) == (val & 0x00FFFFFF),
                    onTap: () => _setColor(Color(val)),
                    theme: theme,
                  );
                }).toList(),
              ),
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
          onPressed: () => Navigator.pop(context, c.toARGB32()),
          child: const Text('Use Color'),
        ),
      ],
    );
  }

  Widget _rgbRow(
    String label,
    int value,
    Color activeColor,
    ValueChanged<int> onChanged,
  ) {
    return SizedBox(
      height: 30,
      child: Row(
        children: [
          SizedBox(
            width: 16,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
          Expanded(
            child: Slider(
              value: value.toDouble(),
              min: 0,
              max: 255,
              activeColor: activeColor,
              onChanged: (v) => onChanged(v.round()),
            ),
          ),
          SizedBox(
            width: 30,
            child: Text(
              '$value',
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _swatchCircle(
    int colorVal, {
    required bool selected,
    required VoidCallback onTap,
    required ThemeData theme,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: Color(0xFF000000 | colorVal),
          shape: BoxShape.circle,
          border: Border.all(
            color: selected
                ? theme.colorScheme.primary
                : theme.colorScheme.outlineVariant,
            width: selected ? 2.8 : 1.0,
          ),
        ),
      ),
    );
  }
}

class _SaturationValueBox extends StatelessWidget {
  const _SaturationValueBox({
    required this.hsv,
    required this.onChanged,
  });

  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  void _updateFromLocal(Offset pos, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final s = (pos.dx / size.width).clamp(0.0, 1.0);
    final v = (1.0 - (pos.dy / size.height)).clamp(0.0, 1.0);
    onChanged(hsv.withSaturation(s).withValue(v));
  }

  @override
  Widget build(BuildContext context) {
    const height = 165.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, height);
        final thumbX = hsv.saturation * size.width;
        final thumbY = (1.0 - hsv.value) * size.height;
        final hueColor = HSVColor.fromAHSV(1.0, hsv.hue, 1.0, 1.0).toColor();

        return GestureDetector(
          onPanDown: (d) => _updateFromLocal(d.localPosition, size),
          onPanUpdate: (d) => _updateFromLocal(d.localPosition, size),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: size.width,
              height: height,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Colors.white, hueColor],
                        ),
                      ),
                    ),
                  ),
                  const Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: (thumbX - 9).clamp(
                      0.0,
                      size.width > 18 ? size.width - 18 : 0.0,
                    ),
                    top: (thumbY - 9).clamp(0.0, height - 18),
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2.5),
                        boxShadow: const [
                          BoxShadow(color: Colors.black54, blurRadius: 3),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HueSliderBar extends StatelessWidget {
  const _HueSliderBar({
    required this.hue,
    required this.onChanged,
  });

  final double hue;
  final ValueChanged<double> onChanged;

  void _update(Offset pos, double width) {
    if (width <= 0) return;
    final nextHue = ((pos.dx / width).clamp(0.0, 1.0)) * 360.0;
    onChanged(nextHue);
  }

  @override
  Widget build(BuildContext context) {
    const colors = [
      Color(0xFFFF0000),
      Color(0xFFFFFF00),
      Color(0xFF00FF00),
      Color(0xFF00FFFF),
      Color(0xFF0000FF),
      Color(0xFFFF00FF),
      Color(0xFFFF0000),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final thumbX = (hue / 360.0).clamp(0.0, 1.0) * w;
        return GestureDetector(
          onPanDown: (d) => _update(d.localPosition, w),
          onPanUpdate: (d) => _update(d.localPosition, w),
          child: SizedBox(
            height: 24,
            width: w,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 16,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    gradient: const LinearGradient(colors: colors),
                  ),
                ),
                Positioned(
                  left: (thumbX - 10).clamp(0.0, w > 20 ? w - 20 : 0.0),
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: HSVColor.fromAHSV(1.0, hue, 1.0, 1.0).toColor(),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2.5),
                      boxShadow: const [
                        BoxShadow(color: Colors.black45, blurRadius: 3),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
