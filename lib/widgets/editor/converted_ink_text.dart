import 'package:flutter/material.dart';

import '../../models/ink_models.dart';
import '../../utils/text_placement.dart';

/// Fits an existing conversion without changing its stored bounds or ink.
class ConvertedInkText extends StatelessWidget {
  const ConvertedInkText(this.box, {super.key});

  final TextElement box;

  @override
  Widget build(BuildContext context) {
    final single = TextPlacement.singleLine(
      box,
      MediaQuery.textScalerOf(context),
    );
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: TextPlacement.alignment(box),
      child: SizedBox(
        width: single ? null : (box.width - 12).clamp(0.0, double.infinity),
        child: Text(
          box.text,
          style: TextPlacement.styleFor(box, box.fontSize),
          textAlign: box.align.toFlutterTextAlign(),
          softWrap: !single,
        ),
      ),
    );
  }
}
