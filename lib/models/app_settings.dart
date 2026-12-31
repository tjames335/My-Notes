import 'package:flutter/material.dart';

import 'enums.dart';

class PenPresetSlot {
  const PenPresetSlot({
    required this.id,
    required this.tool,
    required this.colorValue,
    required this.width,
    this.opacity = 1.0,
  });

  final String id;
  final PenToolType tool;
  final int colorValue;
  final double width;
  final double opacity;

  PenPresetSlot copyWith({
    String? id,
    PenToolType? tool,
    int? colorValue,
    double? width,
    double? opacity,
  }) {
    return PenPresetSlot(
      id: id ?? this.id,
      tool: tool ?? this.tool,
      colorValue: colorValue ?? this.colorValue,
      width: width ?? this.width,
      opacity: opacity ?? this.opacity,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'tool': tool.name,
        'color': colorValue,
        'width': width,
        'opacity': opacity,
      };

  factory PenPresetSlot.fromJson(Map<String, dynamic> json) {
    return PenPresetSlot(
      id: json['id'] as String? ?? 'slot',
      tool: PenToolType.fromName(json['tool'] as String?),
      colorValue: (json['color'] as num?)?.toInt() ?? 0xFF1A1D24,
      width: (json['width'] as num?)?.toDouble() ?? 3.0,
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
    );
  }

  static List<PenPresetSlot> defaults() => const [
        PenPresetSlot(
          id: 'p1',
          tool: PenToolType.fountain,
          colorValue: 0xFF1A1D24,
          width: 3.0,
        ),
        PenPresetSlot(
          id: 'p2',
          tool: PenToolType.ballpoint,
          colorValue: 0xFF2563EB,
          width: 2.5,
        ),
        PenPresetSlot(
          id: 'p3',
          tool: PenToolType.ballpoint,
          colorValue: 0xFFDC2626,
          width: 2.5,
        ),
        PenPresetSlot(
          id: 'p4',
          tool: PenToolType.highlighter,
          colorValue: 0xFFFACC15,
          width: 20.0,
          opacity: 0.38,
        ),
        PenPresetSlot(
          id: 'p5',
          tool: PenToolType.highlighter,
          colorValue: 0xFF34D399,
          width: 20.0,
          opacity: 0.38,
        ),
      ];
}

class AppSettings {
  AppSettings({
    this.themeMode = ThemeMode.system,
    this.palmRejection = true,
    this.shapeHoldSnap = true,
    this.smartInkProtection = true,
    this.showZoomBadge = true,
    this.eraserRadius = 18.0,
    List<PenPresetSlot>? penPresets,
    List<int> recentColors = const [],
    this.aiEndpoint = 'https://generativelanguage.googleapis.com/v1beta',
    this.aiApiKey = '',
    this.aiModel = '',
    this.sortBy = NotebookSortBy.updatedDesc,
  })  : penPresets = List.unmodifiable(penPresets ?? PenPresetSlot.defaults()),
        recentColors = List.unmodifiable(recentColors);

  final ThemeMode themeMode;
  final bool palmRejection;
  final bool shapeHoldSnap;
  final bool smartInkProtection;
  final bool showZoomBadge;
  final double eraserRadius;
  final List<PenPresetSlot> penPresets;
  final List<int> recentColors;
  final String aiEndpoint;
  final String aiApiKey;
  final String aiModel;
  final NotebookSortBy sortBy;

  bool get hasAiKey => aiApiKey.trim().isNotEmpty;

  AppSettings copyWith({
    ThemeMode? themeMode,
    bool? palmRejection,
    bool? shapeHoldSnap,
    bool? smartInkProtection,
    bool? showZoomBadge,
    double? eraserRadius,
    List<PenPresetSlot>? penPresets,
    List<int>? recentColors,
    String? aiEndpoint,
    String? aiApiKey,
    String? aiModel,
    NotebookSortBy? sortBy,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      palmRejection: palmRejection ?? this.palmRejection,
      shapeHoldSnap: shapeHoldSnap ?? this.shapeHoldSnap,
      smartInkProtection: smartInkProtection ?? this.smartInkProtection,
      showZoomBadge: showZoomBadge ?? this.showZoomBadge,
      eraserRadius: eraserRadius ?? this.eraserRadius,
      penPresets: penPresets ?? this.penPresets,
      recentColors: recentColors ?? this.recentColors,
      aiEndpoint: aiEndpoint ?? this.aiEndpoint,
      aiApiKey: aiApiKey ?? this.aiApiKey,
      aiModel: aiModel ?? this.aiModel,
      sortBy: sortBy ?? this.sortBy,
    );
  }

  Map<String, dynamic> toJson() => {
        'themeMode': themeMode.name,
        'palmRejection': palmRejection,
        'shapeHoldSnap': shapeHoldSnap,
        'smartInkProtection': smartInkProtection,
        'showZoomBadge': showZoomBadge,
        'eraserRadius': eraserRadius,
        'penPresets': penPresets.map((e) => e.toJson()).toList(),
        'recentColors': recentColors,
        'aiEndpoint': aiEndpoint,
        'aiApiKey': aiApiKey,
        'aiModel': aiModel,
        'sortBy': sortBy.name,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final themeStr = json['themeMode'] as String?;
    final theme = ThemeMode.values.firstWhere(
      (e) => e.name == themeStr,
      orElse: () => ThemeMode.system,
    );
    final rawPresets = (json['penPresets'] as List<dynamic>?)
        ?.whereType<Map<String, dynamic>>()
        .map(PenPresetSlot.fromJson)
        .toList();
    final rawRecent = (json['recentColors'] as List<dynamic>?)
        ?.whereType<num>()
        .map((e) => e.toInt())
        .toList();
    return AppSettings(
      themeMode: theme,
      palmRejection: json['palmRejection'] as bool? ?? true,
      shapeHoldSnap: json['shapeHoldSnap'] as bool? ?? true,
      smartInkProtection: json['smartInkProtection'] as bool? ?? true,
      showZoomBadge: json['showZoomBadge'] as bool? ?? true,
      eraserRadius: (json['eraserRadius'] as num?)?.toDouble() ?? 18.0,
      penPresets: (rawPresets != null && rawPresets.isNotEmpty)
          ? rawPresets
          : PenPresetSlot.defaults(),
      recentColors: rawRecent ?? const [],
      aiEndpoint: json['aiEndpoint'] as String? ??
          'https://generativelanguage.googleapis.com/v1beta',
      aiApiKey: json['aiApiKey'] as String? ?? '',
      aiModel: json['aiModel'] as String? ?? '',
      sortBy: NotebookSortBy.fromName(json['sortBy'] as String?),
    );
  }
}
