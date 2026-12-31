import 'ink_models.dart';
import 'note_page.dart';

/// A clipboard selection or a whole page's elements. Each paste gets
/// independent identifiers, including the ink hidden behind conversions.
class PageFragment {
  const PageFragment({
    required this.strokes,
    required this.conversions,
    required this.shapes,
    required this.textBoxes,
    required this.stickyNotes,
    required this.images,
    required this.tapes,
  });

  final List<InkStroke> strokes;
  final List<InkConversion> conversions;
  final List<ShapeElement> shapes;
  final List<TextElement> textBoxes;
  final List<StickyNoteElement> stickyNotes;
  final List<ImageElement> images;
  final List<RecallTapeElement> tapes;

  bool get isEmpty =>
      strokes.isEmpty &&
      shapes.isEmpty &&
      textBoxes.isEmpty &&
      stickyNotes.isEmpty &&
      images.isEmpty &&
      tapes.isEmpty;

  factory PageFragment.whole(NotePage page) => PageFragment(
    strokes: page.strokes,
    conversions: page.conversions,
    shapes: page.shapes,
    textBoxes: page.textBoxes,
    stickyNotes: page.stickyNotes,
    images: page.images,
    tapes: page.tapes,
  );

  PageFragment copy(String Function() nextId, {double offset = 0}) {
    final ids = {for (final stroke in strokes) stroke.id: nextId()};
    return PageFragment(
      strokes: [
        for (final s in strokes)
          (offset == 0 ? s : s.translate(offset, offset)).copyWith(
            id: ids[s.id]!,
          ),
      ],
      conversions: [
        for (final c in conversions)
          if (c.ids.isNotEmpty && c.ids.every(ids.containsKey))
            InkConversion(
              c.text,
              {for (final id in c.ids) ids[id]!},
              [for (final s in c.source) s.copyWith(id: nextId())],
              // Restore computes the displacement from this original anchor.
              c.anchor,
              caseStyle: c.caseStyle,
            ),
      ],
      shapes: [
        for (final s in shapes)
          s.translate(offset, offset).copyWith(id: nextId()),
      ],
      textBoxes: [
        for (final t in textBoxes)
          t.copyWith(
            id: nextId(),
            x: t.x + offset,
            y: t.y + offset,
            originalInk: [
              for (final s in t.originalInk) s.copyWith(id: nextId()),
            ],
          ),
      ],
      stickyNotes: [
        for (final s in stickyNotes)
          s.copyWith(id: nextId(), x: s.x + offset, y: s.y + offset),
      ],
      images: [
        for (final i in images)
          i.copyWith(id: nextId(), x: i.x + offset, y: i.y + offset),
      ],
      tapes: [
        for (final t in tapes)
          t.copyWith(id: nextId(), x: t.x + offset, y: t.y + offset),
      ],
    );
  }

  NotePage appendTo(NotePage page) => page.copyWith(
    strokes: [...page.strokes, ...strokes],
    conversions: [...page.conversions, ...conversions],
    ocrText: conversions.isEmpty
        ? page.ocrText
        : [
            if (page.ocrText.isNotEmpty) page.ocrText,
            for (final c in conversions) c.text,
          ].join(' '),
    shapes: [...page.shapes, ...shapes],
    textBoxes: [...page.textBoxes, ...textBoxes],
    stickyNotes: [...page.stickyNotes, ...stickyNotes],
    images: [...page.images, ...images],
    tapes: [...page.tapes, ...tapes],
  );

  static NotePage duplicatePage(NotePage page, String Function() nextId) {
    final items = PageFragment.whole(page).copy(nextId);
    return page.copyWith(
      id: nextId(),
      strokes: items.strokes,
      conversions: items.conversions,
      ocrText: page.ocrText,
      shapes: items.shapes,
      textBoxes: items.textBoxes,
      stickyNotes: items.stickyNotes,
      images: items.images,
      tapes: items.tapes,
    );
  }
}
