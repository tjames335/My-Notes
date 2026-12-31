import 'dart:math' as math;
import 'dart:ui';

import 'enums.dart';

class StrokePoint {
  const StrokePoint({
    required this.x,
    required this.y,
    this.pressure = 0.5,
    this.timestampMs = 0,
  });

  final double x;
  final double y;
  final double pressure;
  final int timestampMs;

  Offset get offset => Offset(x, y);

  StrokePoint translate(double dx, double dy) => StrokePoint(
        x: x + dx,
        y: y + dy,
        pressure: pressure,
        timestampMs: timestampMs,
      );

  StrokePoint scaleAround(Offset center, double sx, double sy) => StrokePoint(
        x: center.dx + (x - center.dx) * sx,
        y: center.dy + (y - center.dy) * sy,
        pressure: pressure,
        timestampMs: timestampMs,
      );

  Map<String, dynamic> toJson() => {
        'x': x,
        'y': y,
        'p': pressure,
        't': timestampMs,
      };

  factory StrokePoint.fromJson(Map<String, dynamic> json) {
    return StrokePoint(
      x: (json['x'] as num?)?.toDouble() ?? 0.0,
      y: (json['y'] as num?)?.toDouble() ?? 0.0,
      pressure: (json['p'] as num?)?.toDouble() ?? 0.5,
      timestampMs: (json['t'] as num?)?.toInt() ?? 0,
    );
  }
}

class InkStroke {
  InkStroke({
    required this.id,
    required this.tool,
    required this.colorValue,
    required this.width,
    this.opacity = 1.0,
    required List<StrokePoint> points,
    this.isStraightLine = false,
    this.createdAtMs = 0,
  }) : points = List.unmodifiable(points);

  final String id;
  final PenToolType tool;
  final int colorValue;
  final double width;
  final double opacity;
  final List<StrokePoint> points;
  final bool isStraightLine;
  final int createdAtMs;

  Color get color => Color(colorValue);

  Rect get bounds {
    if (points.isEmpty) return Rect.zero;
    double minX = points.first.x;
    double maxX = points.first.x;
    double minY = points.first.y;
    double maxY = points.first.y;
    for (final p in points) {
      if (p.x < minX) minX = p.x;
      if (p.x > maxX) maxX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.y > maxY) maxY = p.y;
    }
    final pad = math.max(width, 4.0);
    return Rect.fromLTRB(minX - pad, minY - pad, maxX + pad, maxY + pad);
  }

  InkStroke copyWith({
    String? id,
    PenToolType? tool,
    int? colorValue,
    double? width,
    double? opacity,
    List<StrokePoint>? points,
    bool? isStraightLine,
    int? createdAtMs,
  }) {
    return InkStroke(
      id: id ?? this.id,
      tool: tool ?? this.tool,
      colorValue: colorValue ?? this.colorValue,
      width: width ?? this.width,
      opacity: opacity ?? this.opacity,
      points: points ?? this.points,
      isStraightLine: isStraightLine ?? this.isStraightLine,
      createdAtMs: createdAtMs ?? this.createdAtMs,
    );
  }

  InkStroke translate(double dx, double dy) => copyWith(
        points: points.map((p) => p.translate(dx, dy)).toList(),
      );

  InkStroke scaleAround(Offset center, double sx, double sy) => copyWith(
        points: points.map((p) => p.scaleAround(center, sx, sy)).toList(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'tool': tool.name,
        'color': colorValue,
        'width': width,
        'opacity': opacity,
        'straight': isStraightLine,
        'createdAtMs': createdAtMs,
        'points': points.map((p) => p.toJson()).toList(),
      };

  factory InkStroke.fromJson(Map<String, dynamic> json) {
    final rawPoints = (json['points'] as List<dynamic>? ?? const []);
    return InkStroke(
      id: json['id'] as String? ?? '',
      tool: PenToolType.fromName(json['tool'] as String?),
      colorValue: (json['color'] as num?)?.toInt() ?? 0xFF1A1D24,
      width: (json['width'] as num?)?.toDouble() ?? 3.0,
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
      isStraightLine: json['straight'] as bool? ?? false,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      points: rawPoints
          .whereType<Map<String, dynamic>>()
          .map(StrokePoint.fromJson)
          .toList(),
    );
  }
}

class ShapeElement {
  const ShapeElement({
    required this.id,
    required this.kind,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    required this.strokeColorValue,
    this.fillColorValue,
    this.strokeWidth = 3.0,
    this.dashed = false,
    this.corners = const [],
  });

  final String id;
  final ShapeKind kind;
  final double x1;
  final double y1;
  final double x2;
  final double y2;
  final int strokeColorValue;
  final int? fillColorValue;
  final double strokeWidth;
  final bool dashed;
  // Relative to bounds so moving and scaling preserve the drawn orientation.
  final List<Offset> corners;

  Rect get bounds {
    final left = math.min(x1, x2);
    final top = math.min(y1, y2);
    final right = math.max(x1, x2);
    final bottom = math.max(y1, y2);
    return Rect.fromLTRB(left, top, right, bottom);
  }

  ShapeElement copyWith({
    String? id,
    ShapeKind? kind,
    double? x1,
    double? y1,
    double? x2,
    double? y2,
    int? strokeColorValue,
    int? fillColorValue,
    bool clearFill = false,
    double? strokeWidth,
    bool? dashed,
  }) {
    return ShapeElement(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      x1: x1 ?? this.x1,
      y1: y1 ?? this.y1,
      x2: x2 ?? this.x2,
      y2: y2 ?? this.y2,
      strokeColorValue: strokeColorValue ?? this.strokeColorValue,
      fillColorValue: clearFill ? null : (fillColorValue ?? this.fillColorValue),
      strokeWidth: strokeWidth ?? this.strokeWidth,
      dashed: dashed ?? this.dashed,
      corners: corners,
    );
  }

  ShapeElement translate(double dx, double dy) => copyWith(
        x1: x1 + dx,
        y1: y1 + dy,
        x2: x2 + dx,
        y2: y2 + dy,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'x1': x1,
        'y1': y1,
        'x2': x2,
        'y2': y2,
        'strokeColor': strokeColorValue,
        'fillColor': fillColorValue,
        'strokeWidth': strokeWidth,
        'dashed': dashed,
        if (corners.isNotEmpty)
          'corners': [for (final p in corners) [p.dx, p.dy]],
      };

  factory ShapeElement.fromJson(Map<String, dynamic> json) {
    return ShapeElement(
      id: json['id'] as String? ?? '',
      kind: ShapeKind.fromName(json['kind'] as String?),
      x1: (json['x1'] as num?)?.toDouble() ?? 0.0,
      y1: (json['y1'] as num?)?.toDouble() ?? 0.0,
      x2: (json['x2'] as num?)?.toDouble() ?? 100.0,
      y2: (json['y2'] as num?)?.toDouble() ?? 100.0,
      strokeColorValue: (json['strokeColor'] as num?)?.toInt() ?? 0xFF1A1D24,
      fillColorValue: (json['fillColor'] as num?)?.toInt(),
      strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 3.0,
      dashed: json['dashed'] as bool? ?? false,
      corners: [
        for (final pair in json['corners'] as List? ?? const [])
          if (pair is List && pair.length == 2 && pair.every((v) => v is num))
            Offset((pair[0] as num).toDouble(), (pair[1] as num).toDouble()),
      ],
    );
  }
}

class TextElement {
  const TextElement({
    required this.id,
    required this.x,
    required this.y,
    this.width = 240.0,
    this.height = 80.0,
    this.text = '',
    this.fontSize = 18.0,
    this.colorValue = 0xFF1A1D24,
    this.bgColorValue,
    this.bold = false,
    this.italic = false,
    this.align = TextBoxAlign.left,
    this.originalInk = const [],
    this.inkMatchesText = true,
  });

  final String id;
  final double x;
  final double y;
  final double width;
  final double height;
  final String text;
  final double fontSize;
  final int colorValue;
  final int? bgColorValue;
  final bool bold;
  final bool italic;
  final TextBoxAlign align;
  // Offsets are relative to the box, so moving a conversion moves its ink.
  final List<InkStroke> originalInk;
  final bool inkMatchesText;
  List<InkStroke> restoreInk(String Function() nextId) => [
    for (final s in originalInk) s.translate(x, y).copyWith(id: nextId()),
  ];
  static final _myanmar = RegExp(r'[\u1000-\u109F\uAA60-\uAA7F\uA9E0-\uA9FF]');
  bool get isConvertedText => originalInk.isNotEmpty;
  bool get isConvertedMyanmar => originalInk.isNotEmpty && _myanmar.hasMatch(text);
  String? get fontFamily => _myanmar.hasMatch(text) ? 'NotoMyanmar' : null;

  Rect get rect => Rect.fromLTWH(x, y, width, height);

  TextElement copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    String? text,
    double? fontSize,
    int? colorValue,
    int? bgColorValue,
    bool clearBg = false,
    bool? bold,
    bool? italic,
    TextBoxAlign? align,
    List<InkStroke>? originalInk,
  }) {
    return TextElement(
      id: id ?? this.id,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      text: text ?? this.text,
      fontSize: fontSize ?? this.fontSize,
      colorValue: colorValue ?? this.colorValue,
      bgColorValue: clearBg ? null : (bgColorValue ?? this.bgColorValue),
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      align: align ?? this.align,
      originalInk: originalInk ?? this.originalInk,
      inkMatchesText: (originalInk ?? this.originalInk).isEmpty ||
          (inkMatchesText &&
              (text == null || text.toLowerCase() == this.text.toLowerCase())),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'x': x,
        'y': y,
        'w': width,
        'h': height,
        'text': text,
        'fontSize': fontSize,
        'color': colorValue,
        'bgColor': bgColorValue,
        'bold': bold,
        'italic': italic,
        'align': align.name,
        if (originalInk.isNotEmpty) 'inkMatchesText': inkMatchesText,
        if (originalInk.isNotEmpty)
          'originalInk': originalInk.map((s) => s.toJson()).toList(),
      };

  factory TextElement.fromJson(Map<String, dynamic> json) {
    return TextElement(
      id: json['id'] as String? ?? '',
      x: (json['x'] as num?)?.toDouble() ?? 40.0,
      y: (json['y'] as num?)?.toDouble() ?? 40.0,
      width: (json['w'] as num?)?.toDouble() ?? 240.0,
      height: (json['h'] as num?)?.toDouble() ?? 80.0,
      text: json['text'] as String? ?? '',
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 18.0,
      colorValue: (json['color'] as num?)?.toInt() ?? 0xFF1A1D24,
      bgColorValue: (json['bgColor'] as num?)?.toInt(),
      bold: json['bold'] as bool? ?? false,
      italic: json['italic'] as bool? ?? false,
      align: TextBoxAlign.fromName(json['align'] as String?),
      // Older boxes did not record whether the recognized spelling was
      // edited. Keep their ink restorable without guessing its letter labels.
      inkMatchesText: json['inkMatchesText'] as bool? ??
          (json['originalInk'] as List? ?? const []).isEmpty,
      originalInk: (json['originalInk'] as List? ?? const [])
          .whereType<Map<String, dynamic>>().map(InkStroke.fromJson).toList(),
    );
  }
}

class StickyNoteElement {
  const StickyNoteElement({
    required this.id,
    required this.x,
    required this.y,
    this.width = 210.0,
    this.height = 190.0,
    this.text = '',
    this.color = StickyColor.yellow,
    this.minimized = false,
  });

  final String id;
  final double x;
  final double y;
  final double width;
  final double height;
  final String text;
  final StickyColor color;
  final bool minimized;

  Rect get rect => Rect.fromLTWH(x, y, width, minimized ? 44.0 : height);

  StickyNoteElement copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    String? text,
    StickyColor? color,
    bool? minimized,
  }) {
    return StickyNoteElement(
      id: id ?? this.id,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      text: text ?? this.text,
      color: color ?? this.color,
      minimized: minimized ?? this.minimized,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'x': x,
        'y': y,
        'w': width,
        'h': height,
        'text': text,
        'color': color.name,
        'minimized': minimized,
      };

  factory StickyNoteElement.fromJson(Map<String, dynamic> json) {
    return StickyNoteElement(
      id: json['id'] as String? ?? '',
      x: (json['x'] as num?)?.toDouble() ?? 60.0,
      y: (json['y'] as num?)?.toDouble() ?? 60.0,
      width: (json['w'] as num?)?.toDouble() ?? 210.0,
      height: (json['h'] as num?)?.toDouble() ?? 190.0,
      text: json['text'] as String? ?? '',
      color: StickyColor.fromName(json['color'] as String?),
      minimized: json['minimized'] as bool? ?? false,
    );
  }
}

class ImageElement {
  const ImageElement({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.imageFileName,
    this.opacity = 1.0,
  });

  final String id;
  final double x;
  final double y;
  final double width;
  final double height;
  final String imageFileName;
  final double opacity;

  Rect get rect => Rect.fromLTWH(x, y, width, height);

  ImageElement copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    String? imageFileName,
    double? opacity,
  }) {
    return ImageElement(
      id: id ?? this.id,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      imageFileName: imageFileName ?? this.imageFileName,
      opacity: opacity ?? this.opacity,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'x': x,
        'y': y,
        'w': width,
        'h': height,
        'file': imageFileName,
        'opacity': opacity,
      };

  factory ImageElement.fromJson(Map<String, dynamic> json) {
    return ImageElement(
      id: json['id'] as String? ?? '',
      x: (json['x'] as num?)?.toDouble() ?? 60.0,
      y: (json['y'] as num?)?.toDouble() ?? 60.0,
      width: (json['w'] as num?)?.toDouble() ?? 260.0,
      height: (json['h'] as num?)?.toDouble() ?? 200.0,
      imageFileName: json['file'] as String? ?? '',
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
    );
  }
}

class RecallTapeElement {
  const RecallTapeElement({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.colorValue = 0xFF6366F1,
    this.revealed = false,
  });

  final String id;
  final double x;
  final double y;
  final double width;
  final double height;
  final int colorValue;
  final bool revealed;

  Rect get rect => Rect.fromLTWH(x, y, width, height);

  RecallTapeElement copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? colorValue,
    bool? revealed,
  }) {
    return RecallTapeElement(
      id: id ?? this.id,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      colorValue: colorValue ?? this.colorValue,
      revealed: revealed ?? this.revealed,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'x': x,
        'y': y,
        'w': width,
        'h': height,
        'color': colorValue,
        'revealed': revealed,
      };

  factory RecallTapeElement.fromJson(Map<String, dynamic> json) {
    return RecallTapeElement(
      id: json['id'] as String? ?? '',
      x: (json['x'] as num?)?.toDouble() ?? 40.0,
      y: (json['y'] as num?)?.toDouble() ?? 40.0,
      width: (json['w'] as num?)?.toDouble() ?? 160.0,
      height: (json['h'] as num?)?.toDouble() ?? 34.0,
      colorValue: (json['color'] as num?)?.toInt() ?? 0xFF6366F1,
      revealed: json['revealed'] as bool? ?? false,
    );
  }
}
