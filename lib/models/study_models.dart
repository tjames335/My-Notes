import 'enums.dart';
import 'note_page.dart';

class AudioRecording {
  const AudioRecording({
    required this.id,
    required this.title,
    required this.fileName,
    required this.durationMs,
    required this.createdAtMs,
    this.pageIndex = 0,
  });

  final String id;
  final String title;
  final String fileName;
  final int durationMs;
  final int createdAtMs;
  final int pageIndex;

  AudioRecording copyWith({
    String? id,
    String? title,
    String? fileName,
    int? durationMs,
    int? createdAtMs,
    int? pageIndex,
  }) {
    return AudioRecording(
      id: id ?? this.id,
      title: title ?? this.title,
      fileName: fileName ?? this.fileName,
      durationMs: durationMs ?? this.durationMs,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      pageIndex: pageIndex ?? this.pageIndex,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'file': fileName,
    'durationMs': durationMs,
    'createdAtMs': createdAtMs,
    'pageIndex': pageIndex,
  };

  factory AudioRecording.fromJson(Map<String, dynamic> json) {
    return AudioRecording(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? 'Lecture Audio',
      fileName: json['file'] as String? ?? '',
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      pageIndex: (json['pageIndex'] as num?)?.toInt() ?? 0,
    );
  }
}

class Flashcard {
  const Flashcard({
    required this.id,
    required this.front,
    required this.back,
    this.pageIndex = 0,
    this.easeLevel = 0,
    this.correctCount = 0,
    this.nextReviewAtMs = 0,
  });

  final String id;
  final String front;
  final String back;
  final int pageIndex;
  final int easeLevel;
  final int correctCount;
  final int nextReviewAtMs;

  Flashcard copyWith({
    String? id,
    String? front,
    String? back,
    int? pageIndex,
    int? easeLevel,
    int? correctCount,
    int? nextReviewAtMs,
  }) {
    return Flashcard(
      id: id ?? this.id,
      front: front ?? this.front,
      back: back ?? this.back,
      pageIndex: pageIndex ?? this.pageIndex,
      easeLevel: easeLevel ?? this.easeLevel,
      correctCount: correctCount ?? this.correctCount,
      nextReviewAtMs: nextReviewAtMs ?? this.nextReviewAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'front': front,
    'back': back,
    'pageIndex': pageIndex,
    'easeLevel': easeLevel,
    'correctCount': correctCount,
    'nextReviewAtMs': nextReviewAtMs,
  };

  factory Flashcard.fromJson(Map<String, dynamic> json) {
    return Flashcard(
      id: json['id'] as String? ?? '',
      front: json['front'] as String? ?? '',
      back: json['back'] as String? ?? '',
      pageIndex: (json['pageIndex'] as num?)?.toInt() ?? 0,
      easeLevel: (json['easeLevel'] as num?)?.toInt() ?? 0,
      correctCount: (json['correctCount'] as num?)?.toInt() ?? 0,
      nextReviewAtMs: (json['nextReviewAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class FolderItem {
  const FolderItem({
    required this.id,
    required this.name,
    this.parentId,
    this.colorValue = 0xFF4F46E5,
    required this.createdAtMs,
  });

  final String id;
  final String name;
  final String? parentId;
  final int colorValue;
  final int createdAtMs;

  FolderItem copyWith({
    String? id,
    String? name,
    String? parentId,
    bool clearParent = false,
    int? colorValue,
    int? createdAtMs,
  }) {
    return FolderItem(
      id: id ?? this.id,
      name: name ?? this.name,
      parentId: clearParent ? null : (parentId ?? this.parentId),
      colorValue: colorValue ?? this.colorValue,
      createdAtMs: createdAtMs ?? this.createdAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'parentId': parentId,
    'color': colorValue,
    'createdAtMs': createdAtMs,
  };

  factory FolderItem.fromJson(Map<String, dynamic> json) {
    return FolderItem(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Folder',
      parentId: json['parentId'] as String?,
      colorValue: (json['color'] as num?)?.toInt() ?? 0xFF4F46E5,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class NotebookCover {
  const NotebookCover({
    this.style = CoverStyle.striped,
    this.colorValue = 0xFF3B82F6,
    this.accentColorValue = 0xFF1D4ED8,
    this.iconName = 'book',
  });

  final CoverStyle style;
  final int colorValue;
  final int accentColorValue;
  final String iconName;

  NotebookCover copyWith({
    CoverStyle? style,
    int? colorValue,
    int? accentColorValue,
    String? iconName,
  }) {
    return NotebookCover(
      style: style ?? this.style,
      colorValue: colorValue ?? this.colorValue,
      accentColorValue: accentColorValue ?? this.accentColorValue,
      iconName: iconName ?? this.iconName,
    );
  }

  Map<String, dynamic> toJson() => {
    'style': style.name,
    'color': colorValue,
    'accent': accentColorValue,
    'icon': iconName,
  };

  factory NotebookCover.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const NotebookCover();
    return NotebookCover(
      style: CoverStyle.fromName(json['style'] as String?),
      colorValue: (json['color'] as num?)?.toInt() ?? 0xFF3B82F6,
      accentColorValue: (json['accent'] as num?)?.toInt() ?? 0xFF1D4ED8,
      iconName: json['icon'] as String? ?? 'book',
    );
  }
}

class Notebook {
  Notebook({
    required this.id,
    required this.title,
    this.folderId,
    List<String> tags = const [],
    this.isFavorite = false,
    this.isTrashed = false,
    this.trashedAtMs,
    this.isPdfNotebook = false,
    this.sourcePdfName,
    this.cover = const NotebookCover(),
    this.defaultTemplate = PaperTemplate.ruled,
    this.defaultPaperColor = PaperColorPreset.white,
    this.pageWidth = 794.0,
    this.pageHeight = 1123.0,
    List<NotePage> pages = const [],
    List<AudioRecording> recordings = const [],
    List<Flashcard> flashcards = const [],
    required this.createdAtMs,
    required this.updatedAtMs,
    this.lastOpenedPage = 0,
    this.summaryCount,
    this.guideVersion,
  }) : tags = List.unmodifiable(tags),
       pages = List.unmodifiable(pages),
       recordings = List.unmodifiable(recordings),
       flashcards = List.unmodifiable(flashcards);

  final String id;
  final String title;
  final String? folderId;
  final List<String> tags;
  final bool isFavorite;
  final bool isTrashed;
  final int? trashedAtMs;
  final bool isPdfNotebook;
  final String? sourcePdfName;
  final NotebookCover cover;
  final PaperTemplate defaultTemplate;
  final PaperColorPreset defaultPaperColor;
  final double pageWidth;
  final double pageHeight;
  final List<NotePage> pages;
  final List<AudioRecording> recordings;
  final List<Flashcard> flashcards;
  final int createdAtMs;
  final int updatedAtMs;
  final int lastOpenedPage;
  final int? summaryCount;
  final int? guideVersion;
  int get pageCount => summaryCount ?? pages.length;

  String get fullSearchText {
    final buffer = StringBuffer();
    buffer.writeln(title);
    for (final tag in tags) {
      buffer.writeln(tag);
    }
    if (sourcePdfName != null) buffer.writeln(sourcePdfName);
    for (final p in pages) {
      buffer.writeln(p.searchableText);
    }
    for (final f in flashcards) {
      buffer.writeln(f.front);
      buffer.writeln(f.back);
    }
    return buffer.toString().toLowerCase();
  }

  Notebook copyWith({
    String? id,
    String? title,
    String? folderId,
    bool clearFolder = false,
    List<String>? tags,
    bool? isFavorite,
    bool? isTrashed,
    int? trashedAtMs,
    bool clearTrashedAt = false,
    bool? isPdfNotebook,
    String? sourcePdfName,
    NotebookCover? cover,
    PaperTemplate? defaultTemplate,
    PaperColorPreset? defaultPaperColor,
    double? pageWidth,
    double? pageHeight,
    List<NotePage>? pages,
    List<AudioRecording>? recordings,
    List<Flashcard>? flashcards,
    int? createdAtMs,
    int? updatedAtMs,
    int? lastOpenedPage,
    int? summaryCount,
    int? guideVersion,
  }) {
    return Notebook(
      id: id ?? this.id,
      title: title ?? this.title,
      folderId: clearFolder ? null : (folderId ?? this.folderId),
      tags: tags ?? this.tags,
      isFavorite: isFavorite ?? this.isFavorite,
      isTrashed: isTrashed ?? this.isTrashed,
      trashedAtMs: clearTrashedAt ? null : (trashedAtMs ?? this.trashedAtMs),
      isPdfNotebook: isPdfNotebook ?? this.isPdfNotebook,
      sourcePdfName: sourcePdfName ?? this.sourcePdfName,
      cover: cover ?? this.cover,
      defaultTemplate: defaultTemplate ?? this.defaultTemplate,
      defaultPaperColor: defaultPaperColor ?? this.defaultPaperColor,
      pageWidth: pageWidth ?? this.pageWidth,
      pageHeight: pageHeight ?? this.pageHeight,
      pages: pages ?? this.pages,
      recordings: recordings ?? this.recordings,
      flashcards: flashcards ?? this.flashcards,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      lastOpenedPage: lastOpenedPage ?? this.lastOpenedPage,
      summaryCount: pages == null ? (summaryCount ?? this.summaryCount) : null,
      guideVersion: guideVersion ?? this.guideVersion,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'folderId': folderId,
    'tags': tags,
    'isFavorite': isFavorite,
    'isTrashed': isTrashed,
    'trashedAtMs': trashedAtMs,
    'isPdfNotebook': isPdfNotebook,
    'sourcePdfName': sourcePdfName,
    'cover': cover.toJson(),
    'defaultTemplate': defaultTemplate.name,
    'defaultPaperColor': defaultPaperColor.name,
    'pageWidth': pageWidth,
    'pageHeight': pageHeight,
    'pages': pages.map((p) => p.toJson()).toList(),
    'recordings': recordings.map((r) => r.toJson()).toList(),
    'flashcards': flashcards.map((f) => f.toJson()).toList(),
    'createdAtMs': createdAtMs,
    'updatedAtMs': updatedAtMs,
    'lastOpenedPage': lastOpenedPage,
    if (guideVersion != null) 'guideVersion': guideVersion,
  };

  factory Notebook.fromJson(Map<String, dynamic> json) {
    return Notebook(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? 'Untitled Notebook',
      guideVersion: (json['guideVersion'] as num?)?.toInt(),
      folderId: json['folderId'] as String?,
      tags: (json['tags'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(),
      isFavorite: json['isFavorite'] as bool? ?? false,
      isTrashed: json['isTrashed'] as bool? ?? false,
      trashedAtMs: (json['trashedAtMs'] as num?)?.toInt(),
      isPdfNotebook: json['isPdfNotebook'] as bool? ?? false,
      sourcePdfName: json['sourcePdfName'] as String?,
      cover: NotebookCover.fromJson(json['cover'] as Map<String, dynamic>?),
      defaultTemplate: PaperTemplate.fromName(
        json['defaultTemplate'] as String?,
      ),
      defaultPaperColor: PaperColorPreset.fromName(
        json['defaultPaperColor'] as String?,
      ),
      pageWidth: (json['pageWidth'] as num?)?.toDouble() ?? 794.0,
      pageHeight: (json['pageHeight'] as num?)?.toDouble() ?? 1123.0,
      pages: (json['pages'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(NotePage.fromJson)
          .toList(),
      recordings: (json['recordings'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AudioRecording.fromJson)
          .toList(),
      flashcards: (json['flashcards'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(Flashcard.fromJson)
          .toList(),
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      lastOpenedPage: (json['lastOpenedPage'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Remember the original page through a delete/undo cycle without undoing
/// unrelated flashcard edits or recordings made since the page change.
class PageLinks {
  final _anchors = <String, String>{};
  Notebook apply(Notebook book, List<NotePage> pages) {
    final before = book.pages;
    final indices = {for (final (i, page) in pages.indexed) page.id: i};
    int resolve(String key, int index) {
      if (pages.isEmpty) return 0;
      final original = before.isEmpty
          ? _anchors[key]
          : _anchors.putIfAbsent(
              key,
              () => before[index.clamp(0, before.length - 1)].id,
            );
      return (original == null ? null : indices[original]) ??
          index.clamp(0, pages.length - 1);
    }

    return book.copyWith(
      pages: pages,
      flashcards: [
        for (final c in book.flashcards)
          c.copyWith(pageIndex: resolve('card:${c.id}', c.pageIndex)),
      ],
      recordings: [
        for (final r in book.recordings)
          r.copyWith(pageIndex: resolve('audio:${r.id}', r.pageIndex)),
      ],
    );
  }
}
