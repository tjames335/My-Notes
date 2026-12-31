import 'dart:ui' show Offset, Rect;

import 'enums.dart';
import 'ink_models.dart';

/// Source ink for one styled English word. Text-box conversions keep their
/// originals directly on the text element.
class InkConversion {
  InkConversion(
    this.text,
    this.ids,
    this.source,
    this.anchor, {
    this.caseStyle,
  });

  /// Original case-sensitive style for rerendering a corrected conversion.
  final String? caseStyle;
  final String text;
  final Set<String> ids;
  final List<InkStroke> source;
  final StrokePoint anchor;

  /// Stable selection ID for hand-tool interaction with this transformed text.
  String get selectionId => 'conv:${ids.isEmpty ? text : ids.first}';

  /// Bounding rect covering surviving transformed strokes in [strokes].
  Rect? boundsIn(List<InkStroke> strokes, {double padding = 6.0}) {
    Rect? result;
    for (final s in strokes) {
      if (!ids.contains(s.id)) continue;
      final b = s.bounds;
      result = result == null ? b : result.expandToInclude(b);
    }
    return result?.inflate(padding);
  }

  Map<String, dynamic> toJson() => {
    'text': text,
    'ids': ids.toList(),
    'anchor': anchor.toJson(),
    'source': source.map((s) => s.toJson()).toList(),
    if (caseStyle != null) 'caseStyle': caseStyle,
  };

  factory InkConversion.fromJson(Map<String, dynamic> json) => InkConversion(
    json['text'] as String? ?? '',
    (json['ids'] as List? ?? const []).whereType<String>().toSet(),
    (json['source'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(InkStroke.fromJson)
        .toList(),
    json['anchor'] is Map<String, dynamic>
        ? StrokePoint.fromJson(json['anchor'] as Map<String, dynamic>)
        : const StrokePoint(x: 0, y: 0),
    caseStyle: json['caseStyle'] as String?,
  );
}

class NotePage {
  NotePage({
    required this.id,
    this.deferred = false,
    this.width = 794.0,
    this.height = 1123.0,
    this.template = PaperTemplate.ruled,
    this.paperColor = PaperColorPreset.white,
    this.pdfBackgroundFile,
    this.pdfBackgroundHeight,
    List<InkStroke> strokes = const [],
    List<InkConversion> conversions = const [],
    List<ShapeElement> shapes = const [],
    List<TextElement> textBoxes = const [],
    List<StickyNoteElement> stickyNotes = const [],
    List<ImageElement> images = const [],
    List<RecallTapeElement> tapes = const [],
    this.ocrText = '',
    this.bookmarkTitle,
  }) : strokes = List.unmodifiable(strokes),
       conversions = List.unmodifiable(conversions),
       shapes = List.unmodifiable(shapes),
       textBoxes = List.unmodifiable(textBoxes),
       stickyNotes = List.unmodifiable(stickyNotes),
       images = List.unmodifiable(images),
       tapes = List.unmodifiable(tapes);

  final String id;
  final bool deferred;
  final double width;
  final double height;
  final PaperTemplate template;
  final PaperColorPreset paperColor;
  final String? pdfBackgroundFile;
  // Preserve the original PDF coordinate system when annotations extend the page.
  final double? pdfBackgroundHeight;
  final List<InkStroke> strokes;
  final List<InkConversion> conversions;

  // Conversion text is appended in conversion order. Walk backwards so
  // duplicate words map to their own occurrence and legacy OCR stays intact.
  String editConversionText(Map<InkConversion, String> replacements) {
    var end = ocrText.length;
    final edits = <({int start, int end, String text})>[];
    for (final entry in conversions.reversed) {
      final word = entry.text.trim();
      if (word.isEmpty || end < word.length) continue;
      var pos = ocrText.lastIndexOf(word, end - word.length);
      while (pos >= 0) {
        final right = pos + word.length;
        if ((pos == 0 || ocrText[pos - 1].trim().isEmpty) &&
            (right == ocrText.length || ocrText[right].trim().isEmpty)) {
          final value = replacements[entry];
          if (value != null) edits.add((start: pos, end: right, text: value));
          end = pos;
          break;
        }
        if (pos == 0) break;
        pos = ocrText.lastIndexOf(word, pos - 1);
      }
    }
    var result = ocrText;
    for (final edit in edits) {
      result = result.replaceRange(edit.start, edit.end, edit.text);
    }
    return result.replaceAll(RegExp(r' +'), ' ').trim();
  }

  NotePage restoreConversion(InkConversion entry) {
    final matches = strokes.where((s) => entry.ids.contains(s.id));
    if (matches.isEmpty) {
      return copyWith(
        conversions: conversions.where((c) => !identical(c, entry)).toList(),
        ocrText: editConversionText({entry: ''}),
      );
    }
    final first = matches.first;
    final delta = first.points.isEmpty
        ? Offset.zero
        : first.points.first.offset - entry.anchor.offset;
    return copyWith(
      strokes: [
        for (final s in strokes)
          if (s.id == first.id)
            ...entry.source.map((raw) => raw.translate(delta.dx, delta.dy))
          else if (!entry.ids.contains(s.id))
            s,
      ],
      ocrText: editConversionText({entry: ''}),
    );
  }

  final List<ShapeElement> shapes;
  final List<TextElement> textBoxes;
  final List<StickyNoteElement> stickyNotes;
  final List<ImageElement> images;
  final List<RecallTapeElement> tapes;
  final String ocrText;
  final String? bookmarkTitle;

  bool get isBookmarked =>
      bookmarkTitle != null && bookmarkTitle!.trim().isNotEmpty;

  String get searchableText {
    final buffer = StringBuffer();
    if (bookmarkTitle != null) buffer.writeln(bookmarkTitle);
    final converted = <TextElement>[];
    for (final tb in textBoxes) {
      if (tb.text.isEmpty) continue;
      if (tb.isConvertedText) {
        converted.add(tb);
      } else {
        buffer.writeln(tb.text);
      }
    }
    converted.sort((a, b) => a.rect.center.dy.compareTo(b.rect.center.dy));
    final row = <TextElement>[];
    void flushRow() {
      row.sort((a, b) => a.x.compareTo(b.x));
      TextElement? prev;
      for (final box in row) {
        if (prev != null) {
          final gap = box.x - prev.rect.right;
          buffer.write(gap > prev.height * 2.2 ? '\n' : ' ');
        }
        buffer.write(box.text.trim());
        prev = box;
      }
      if (row.isNotEmpty) buffer.writeln();
      row.clear();
    }

    for (final box in converted) {
      if (row.isNotEmpty) {
        final first = row.first;
        final delta = box.rect.center.dy - first.rect.center.dy;
        if (delta > first.height * .5 || delta > box.height * .5) flushRow();
      }
      row.add(box);
    }
    flushRow();
    for (final sn in stickyNotes) {
      if (sn.text.isNotEmpty) buffer.writeln(sn.text);
    }
    if (ocrText.isNotEmpty) buffer.writeln(ocrText);
    return buffer.toString();
  }

  NotePage copyWith({
    String? id,
    double? width,
    double? height,
    PaperTemplate? template,
    PaperColorPreset? paperColor,
    String? pdfBackgroundFile,
    bool clearPdfBg = false,
    List<InkStroke>? strokes,
    List<InkConversion>? conversions,
    List<ShapeElement>? shapes,
    List<TextElement>? textBoxes,
    List<StickyNoteElement>? stickyNotes,
    List<ImageElement>? images,
    List<RecallTapeElement>? tapes,
    String? ocrText,
    String? bookmarkTitle,
    bool clearBookmark = false,
  }) {
    if (deferred) throw StateError('Load the page before editing');
    var retained = conversions ?? this.conversions;
    if (strokes != null && retained.isNotEmpty) {
      final ids = strokes.map((s) => s.id).toSet();
      if (ocrText == null) {
        final removed = {
          for (final c in retained)
            if (!ids.containsAll(c.ids)) c: '',
        };
        if (removed.isNotEmpty) {
          ocrText =
              (conversions == null
                      ? this
                      : copyWith(conversions: retained, ocrText: this.ocrText))
                  .editConversionText(removed);
        }
      }
      retained = retained.where((c) => ids.containsAll(c.ids)).toList();
    }
    return NotePage(
      conversions: retained,
      id: id ?? this.id,
      width: width ?? this.width,
      height: height ?? this.height,
      template: template ?? this.template,
      paperColor: paperColor ?? this.paperColor,
      pdfBackgroundFile: clearPdfBg
          ? null
          : (pdfBackgroundFile ?? this.pdfBackgroundFile),
      pdfBackgroundHeight:
          clearPdfBg ||
              this.pdfBackgroundFile == null ||
              (pdfBackgroundFile != null &&
                  pdfBackgroundFile != this.pdfBackgroundFile)
          ? null
          : pdfBackgroundHeight ??
                (height != null && height != this.height ? this.height : null),
      strokes: strokes ?? this.strokes,
      shapes: shapes ?? this.shapes,
      textBoxes: textBoxes ?? this.textBoxes,
      stickyNotes: stickyNotes ?? this.stickyNotes,
      images: images ?? this.images,
      tapes: tapes ?? this.tapes,
      ocrText: ocrText ?? this.ocrText,
      bookmarkTitle: clearBookmark
          ? null
          : (bookmarkTitle ?? this.bookmarkTitle),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'width': width,
    'height': height,
    'template': template.name,
    'paperColor': paperColor.name,
    'pdfBg': pdfBackgroundFile,
    if (pdfBackgroundHeight != null) 'pdfHeight': pdfBackgroundHeight,
    if (conversions.isNotEmpty)
      'inkConversions': conversions.map((c) => c.toJson()).toList(),
    'strokes': strokes.map((s) => s.toJson()).toList(),
    'shapes': shapes.map((s) => s.toJson()).toList(),
    'textBoxes': textBoxes.map((t) => t.toJson()).toList(),
    'stickyNotes': stickyNotes.map((s) => s.toJson()).toList(),
    'images': images.map((i) => i.toJson()).toList(),
    'tapes': tapes.map((t) => t.toJson()).toList(),
    'ocrText': ocrText,
    'bookmark': bookmarkTitle,
  };

  factory NotePage.fromJson(Map<String, dynamic> json) {
    return NotePage(
      id: json['id'] as String? ?? '',
      width: (json['width'] as num?)?.toDouble() ?? 794.0,
      height: (json['height'] as num?)?.toDouble() ?? 1123.0,
      template: PaperTemplate.fromName(json['template'] as String?),
      paperColor: PaperColorPreset.fromName(json['paperColor'] as String?),
      pdfBackgroundFile: json['pdfBg'] as String?,
      pdfBackgroundHeight: (json['pdfHeight'] as num?)?.toDouble(),
      conversions: (json['inkConversions'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(InkConversion.fromJson)
          .toList(),
      strokes: (json['strokes'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(InkStroke.fromJson)
          .toList(),
      shapes: (json['shapes'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ShapeElement.fromJson)
          .toList(),
      textBoxes: (json['textBoxes'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(TextElement.fromJson)
          .toList(),
      stickyNotes: (json['stickyNotes'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(StickyNoteElement.fromJson)
          .toList(),
      images: (json['images'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ImageElement.fromJson)
          .toList(),
      tapes: (json['tapes'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(RecallTapeElement.fromJson)
          .toList(),
      ocrText: json['ocrText'] as String? ?? '',
      bookmarkTitle: json['bookmark'] as String?,
    );
  }
}
