import 'package:flutter/material.dart';

enum PaperTemplate {
  blank('Blank', Icons.crop_square_rounded),
  ruled('Ruled', Icons.format_align_justify_rounded),
  wideRuled('Wide Ruled', Icons.view_headline_rounded),
  grid('Grid', Icons.grid_4x4_rounded),
  dotted('Dotted', Icons.grain_rounded),
  cornell('Cornell', Icons.view_sidebar_rounded),
  musicStaff('Music Staff', Icons.music_note_rounded),
  planner('Weekly Planner', Icons.calendar_view_week_rounded);

  const PaperTemplate(this.label, this.icon);
  final String label;
  final IconData icon;

  static PaperTemplate fromName(String? value) {
    return PaperTemplate.values.firstWhere(
      (e) => e.name == value,
      orElse: () => PaperTemplate.ruled,
    );
  }
}

enum PaperColorPreset {
  white('White', Color(0xFFFFFFFF), Color(0xFFD6DCE6), Color(0xFFE8A2A2), Color(0xFF1A1D24)),
  cream('Warm Cream', Color(0xFFFAF6EC), Color(0xFFDCD3BE), Color(0xFFD89A8C), Color(0xFF2B251B)),
  dark('Midnight Dark', Color(0xFF1A1D24), Color(0xFF2E3440), Color(0xFF7B4854), Color(0xFFF3F4F6)),
  mint('Soft Mint', Color(0xFFF1F8F5), Color(0xFFC5DDD1), Color(0xFF9AC2AE), Color(0xFF1B2E26));

  const PaperColorPreset(
    this.label,
    this.background,
    this.lineColor,
    this.accentLineColor,
    this.defaultInkColor,
  );

  final String label;
  final Color background;
  final Color lineColor;
  final Color accentLineColor;
  final Color defaultInkColor;

  static PaperColorPreset fromName(String? value) {
    return PaperColorPreset.values.firstWhere(
      (e) => e.name == value,
      orElse: () => PaperColorPreset.white,
    );
  }
}

enum PenToolType {
  ballpoint('Ballpoint'),
  fountain('Fountain Pen'),
  brush('Brush Pen'),
  pencil('Pencil'),
  highlighter('Highlighter'),
  laser('Laser Pointer'),
  eraserStroke('Stroke Eraser'),
  eraserPartial('Precision Eraser'),
  lasso('Lasso'),
  text('Text Box'),
  stickyNote('Sticky Note'),
  shape('Shapes'),
  tape('Recall Tape'),
  pan('Hand / Pan');

  const PenToolType(this.label);
  final String label;

  bool get isInkTool =>
      this == ballpoint ||
      this == fountain ||
      this == brush ||
      this == pencil ||
      this == highlighter ||
      this == laser;

  bool get isEraser => this == eraserStroke || this == eraserPartial;

  static PenToolType fromName(String? value) {
    return PenToolType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => PenToolType.ballpoint,
    );
  }
}

enum ShapeKind {
  line('Line'),
  arrow('Arrow'),
  rectangle('Rectangle'),
  ellipse('Circle / Oval'),
  triangle('Triangle'),
  axes('XY Axes');

  const ShapeKind(this.label);
  final String label;

  static ShapeKind fromName(String? value) {
    return ShapeKind.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ShapeKind.rectangle,
    );
  }
}

enum StickyColor {
  yellow('Yellow', Color(0xFFFFF3A1), Color(0xFFE6CF4A), Color(0xFF3E3508)),
  pink('Pink', Color(0xFFFFD6E7), Color(0xFFE89BBD), Color(0xFF47122B)),
  blue('Blue', Color(0xFFD0EBFF), Color(0xFF83BFE8), Color(0xFF0E324D)),
  green('Green', Color(0xFFD3F9D8), Color(0xFF85D492), Color(0xFF103F1B)),
  lavender('Lavender', Color(0xFFEAD9FF), Color(0xFFBA97E8), Color(0xFF30174D));

  const StickyColor(this.label, this.fill, this.border, this.textColor);
  final String label;
  final Color fill;
  final Color border;
  final Color textColor;

  static StickyColor fromName(String? value) {
    return StickyColor.values.firstWhere(
      (e) => e.name == value,
      orElse: () => StickyColor.yellow,
    );
  }
}

enum TextBoxAlign {
  left,
  center,
  right;

  TextAlign toFlutterTextAlign() {
    switch (this) {
      case TextBoxAlign.left:
        return TextAlign.left;
      case TextBoxAlign.center:
        return TextAlign.center;
      case TextBoxAlign.right:
        return TextAlign.right;
    }
  }

  static TextBoxAlign fromName(String? value) {
    return TextBoxAlign.values.firstWhere(
      (e) => e.name == value,
      orElse: () => TextBoxAlign.left,
    );
  }
}

enum NotebookSortBy {
  updatedDesc('Recently Edited'),
  createdDesc('Newest Created'),
  titleAsc('Title A–Z');

  const NotebookSortBy(this.label);
  final String label;

  static NotebookSortBy fromName(String? value) {
    return NotebookSortBy.values.firstWhere(
      (e) => e.name == value,
      orElse: () => NotebookSortBy.updatedDesc,
    );
  }
}

enum CoverStyle {
  solid('Classic'),
  striped('Academic Spine'),
  gradient('Gradient'),
  minimal('Minimal');

  const CoverStyle(this.label);
  final String label;

  static CoverStyle fromName(String? value) {
    return CoverStyle.values.firstWhere(
      (e) => e.name == value,
      orElse: () => CoverStyle.striped,
    );
  }
}

enum PageSizePreset {
  a4Portrait('A4 Portrait', 794.0, 1123.0),
  a4Landscape('A4 Landscape', 1123.0, 794.0),
  letterPortrait('US Letter', 816.0, 1056.0),
  tabletWide('Tablet Wide 16:10', 1120.0, 700.0);

  const PageSizePreset(this.label, this.width, this.height);
  final String label;
  final double width;
  final double height;
}
