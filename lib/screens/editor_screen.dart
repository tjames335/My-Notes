import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../models/app_settings.dart';
import '../models/enums.dart';
import '../models/ink_models.dart';
import '../models/note_page.dart';
import '../models/page_fragment.dart';
import '../models/study_models.dart';
import '../services/ai_study_service.dart';
import '../services/audio_service.dart';
import '../services/handwriting_beautifier.dart';
import '../services/handwriting_recognizer.dart';
import '../services/case_memory.dart';
import '../services/ocr_service.dart';
import '../services/pdf_service.dart';
import '../services/shape_recognizer.dart';
import '../services/smart_ink.dart';
import '../utils/text_placement.dart';
import '../services/storage_service.dart';
import '../utils/page_export_renderer.dart';
import '../utils/page_layout.dart';
import '../utils/library_names.dart';
import '../widgets/library_name_field.dart';
import '../utils/stroke_utils.dart';
import '../widgets/editor/audio_recorder_bar.dart';
import '../widgets/editor/capitalization_dialog.dart';
import '../widgets/editor/color_picker_dialog.dart';
import '../widgets/editor/editor_toolbar.dart';
import '../widgets/editor/flashcards_sheet.dart';
import '../widgets/editor/live_handwriting_format_dialog.dart';
import '../widgets/editor/page_elements_layer.dart';
import '../widgets/editor/page_manager_sheet.dart';
import '../widgets/editor/split_reference_pane.dart';
import '../widgets/ink_canvas_painter.dart';
import '../widgets/paper_painter.dart';

class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.notebook,
    required this.allNotebooks,
    required this.settings,
    required this.storage,
    required this.pdfService,
    required this.ocrService,
    this.initialSplitNotebook,
    required this.onSettingsChanged,
  });

  final Notebook notebook;
  final List<Notebook> allNotebooks;
  final AppSettings settings;
  final StorageService storage;
  final PdfService pdfService;
  final OcrService ocrService;
  final Notebook? initialSplitNotebook;
  final ValueChanged<AppSettings> onSettingsChanged;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen>
    with WidgetsBindingObserver {
  static const _uuid = Uuid();
  static const double _pageGap = 28.0;
  static const double _worldPadding = 40.0;

  late Notebook _notebook;
  late AppSettings _settings;
  late final AudioService _audioService;

  final _caseHistory = Expando<CaseEdit>();
  final List<List<NotePage>> _undoStack = [];
  final List<List<NotePage>> _redoStack = [];
  Timer? _saveDebounce;
  Timer? _saveDeadline;

  // Tool state
  PenToolType _activeTool = PenToolType.fountain;
  int? _activePresetIndex = 0;
  int _activeColor = 0xFF1A1D24;
  double _activeWidth = 3.0;
  double _activeOpacity = 1.0;
  ShapeKind _activeShapeKind = ShapeKind.rectangle;
  bool _studyMode = false;
  bool _showAudioBar = false;
  Notebook? _splitNotebook;

  // Viewport transform
  double _scale = 1.0;
  Offset _pan = const Offset(20, 20);
  bool _viewportInitialized = false;
  Size _viewportSize = const Size(800, 1000);
  int _currentPageIndex = 0;

  // Multi-pointer tracking
  final Map<int, Offset> _activePointers = {};
  bool _isTwoFingerGesture = false;
  double _gestureStartScale = 1.0;
  Offset _gestureStartPan = Offset.zero;
  Offset _gestureStartFocal = Offset.zero;
  double _gestureStartSpan = 1.0;

  // Active drawing / editing state
  int? _drawingPointerId;
  int _drawingPageIndex = 0;
  int _strokeStartMs = 0;
  PenToolType? _effectivePointerTool;
  InkStroke? _activeStroke;
  // Only the live preview uses this buffer. Finished pages own frozen points.
  List<StrokePoint> _livePoints = [];
  ShapeElement? _activeShape;
  Offset? _shapeStart;
  Offset? _eraserCursor;
  int? _eraserPageIndex;
  final List<Offset> _eraserPath = [];
  bool _eraserUndoPushed = false;
  final List<StrokePoint> _laserPoints = [];
  int? _laserPageIndex;
  Timer? _laserClearTimer;

  // Hold-to-Snap & Live Handwriting Transform
  Timer? _holdSnapTimer;
  static const _holdSlop = 6.0; // Logical screen pixels, independent of zoom.
  Offset? _snapAnchor;
  int _snapAnchorIndex = 0;
  bool _snappedCurrentStroke = false;
  HandwritingFormatStyle? _liveHandwritingStyle;
  final _inkReviews = <RecognizedHandwritingLine>[];
  final List<String> _livePendingStrokeIds = [];
  String? _livePendingPageId;
  Timer? _liveTransformTimer;
  Future<void> _liveTransforms = Future<void>.value();
  int _liveGeneration = 0;
  String? _statusBanner;
  Timer? _statusBannerTimer;

  // Lasso / Element Selection
  String? _selectedElementId;
  String? _selectedPageId;
  bool _elementInteractionActive = false;
  bool _pointerDownOnInteractiveWidget = false;
  int? _panPointerId;
  Offset? _panPointerStartPos;
  bool _panPointerMoved = false;
  final ValueNotifier<List<NotePage>> _pagesNotifier = ValueNotifier(const []);
  final ValueNotifier<int> _pageIndexNotifier = ValueNotifier(0);
  int _lassoPageIndex = 0;
  final List<Offset> _lassoPolygon = [];
  Set<String> _selStrokes = {};
  Set<String> _selShapes = {};
  Set<String> _selTexts = {};
  Set<String> _selStickies = {};
  Set<String> _selImages = {};
  Set<String> _selTapes = {};
  Offset _lassoDelta = Offset.zero;
  bool _isDraggingLasso = false;
  Offset? _lastLassoDragWorld;
  PageFragment? _clipboard;

  // PDF background image cache
  final Map<String, ui.Image> _pdfImageCache = {};
  final Set<String> _loadingPdfFiles = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _notebook = widget.notebook;
    _layoutPages();
    _settings = widget.settings;
    _splitNotebook = widget.initialSplitNotebook;
    _audioService = AudioService();
    _currentPageIndex = _notebook.lastOpenedPage.clamp(
      0,
      math.max(0, _notebook.pages.length - 1),
    );
    _pagesNotifier.value = _notebook.pages;
    _pageIndexNotifier.value = _currentPageIndex;
    if (_settings.penPresets.isNotEmpty) {
      final slot = _settings.penPresets.first;
      _activeTool = slot.tool;
      _activeColor = slot.colorValue;
      _activeWidth = slot.width;
      _activeOpacity = slot.opacity;
    }
  }

  @override
  void dispose() {
    if (!_leaving &&
        (_saveDebounce?.isActive == true || _saveDeadline?.isActive == true)) {
      unawaited(widget.storage.saveNotebook(_notebook));
    }
    _saveDeadline?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _saveDebounce?.cancel();
    _holdSnapTimer?.cancel();
    _liveTransformTimer?.cancel();
    _laserClearTimer?.cancel();
    _statusBannerTimer?.cancel();
    _pagesNotifier.dispose();
    _pageIndexNotifier.dispose();
    _audioService.dispose();
    for (final img in _pdfImageCache.values) {
      img.dispose();
    }
    super.dispose();
  }

  final _layout = PageLayout();
  double get _worldWidth => _layout.worldWidth;
  double get _worldHeight => _layout.worldHeight;
  void _layoutPages() => _layout.update(
    _notebook.pages,
    _notebook.pageWidth,
    _worldPadding,
    _pageGap,
  );
  int _closestPageIndex(Offset pt) => _layout.closest(pt.dy, _pageGap);
  double _pageLeft(int i) => (_worldWidth - _notebook.pages[i].width) / 2;
  double _pageTop(int i) => _layout.top(i);
  Rect _pageRectInWorld(int i) {
    final p = _notebook.pages[i];
    return Rect.fromLTWH(_pageLeft(i), _layout.top(i), p.width, p.height);
  }

  Offset _viewportToWorld(Offset vp) => (vp - _pan) / _scale;
  int? _hitTestPageIndex(Offset pt) {
    final i = _closestPageIndex(pt);
    return _pageRectInWorld(i).contains(pt) ? i : null;
  }

  int get _firstVisible =>
      math.max(0, _closestPageIndex(_viewportToWorld(Offset.zero)) - 1);
  int get _lastVisible => math.min(
    _layout.length - 1,
    _closestPageIndex(
          _viewportToWorld(_viewportSize.bottomRight(Offset.zero)),
        ) +
        1,
  );

  final _failedPages = <String>{};
  final _inFlight = <String, Future<NotePage>>{};
  Future<bool> _hydrate(Iterable<NotePage> range) async {
    final missing = range.where((p) => p.deferred).map((p) => p.id).toSet();
    if (missing.isEmpty) return true;
    final ids = missing.where((id) => !_inFlight.containsKey(id)).toList();
    if (ids.isNotEmpty) {
      final batch = widget.storage.loadPages(_notebook.id, ids);
      for (final (i, id) in ids.indexed) {
        _inFlight[id] = batch.then((pages) => pages[i]);
      }
    }
    try {
      final ready = await Future.wait(missing.map((id) => _inFlight[id]!));
      if (!mounted) return false;
      _failedPages.removeAll(missing);
      final data = {for (final p in ready) p.id: p};
      List<NotePage> merge(List<NotePage> pages) => [
        for (final p in pages) p.deferred ? data[p.id] ?? p : p,
      ];
      setState(() {
        _notebook = _notebook.copyWith(pages: merge(_notebook.pages));
        for (final history in [_undoStack, _redoStack]) {
          for (var i = 0; i < history.length; i++) {
            history[i].setAll(0, merge(history[i]));
          }
        }
      });
      _pagesNotifier.value = _notebook.pages;
      return true;
    } catch (_) {
      _failedPages.addAll(missing);
      if (mounted) _showBanner('Page unavailable. Try reopening the notebook.');
      return false;
    } finally {
      for (final id in ids) {
        _inFlight.remove(id);
      }
    }
  }

  void _updateCurrentPageFromViewport() {
    final centerWorld = _viewportToWorld(
      Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.35),
    );
    final idx = _closestPageIndex(centerWorld);
    if (idx != _currentPageIndex && mounted) {
      setState(() => _currentPageIndex = idx);
      _pageIndexNotifier.value = idx;
    }
  }

  void _fitPageToWidth(int pageIndex, {bool jumpTop = true}) {
    if (_notebook.pages.isEmpty) return;
    final idx = pageIndex.clamp(0, _notebook.pages.length - 1);
    final page = _notebook.pages[idx];
    final targetScale = ((_viewportSize.width - 36) / page.width).clamp(
      0.4,
      1.8,
    );
    final pageLeft = _pageLeft(idx);
    final pageTop = _pageTop(idx);
    final newPanX =
        (_viewportSize.width - page.width * targetScale) * 0.5 -
        pageLeft * targetScale;
    final newPanY = jumpTop ? (20.0 - pageTop * targetScale) : _pan.dy;
    setState(() {
      _scale = targetScale;
      _pan = Offset(newPanX, newPanY);
      _currentPageIndex = idx;
    });
    _pageIndexNotifier.value = idx;
    _preloadVisiblePdfPages();
  }

  Future<void> _preloadVisiblePdfPages() async {
    final start = math.min(_firstVisible, math.max(0, _currentPageIndex - 2));
    final end = math.max(
      _lastVisible,
      math.min(_notebook.pages.length - 1, _currentPageIndex + 3),
    );
    unawaited(_hydrate(_notebook.pages.getRange(start, end + 1)));
    for (int i = start; i <= end; i++) {
      final file = _notebook.pages[i].pdfBackgroundFile;
      if (file == null ||
          _pdfImageCache.containsKey(file) ||
          _loadingPdfFiles.contains(file)) {
        continue;
      }
      _loadingPdfFiles.add(file);
      _loadPdfImage(file);
    }
  }

  Future<void> _loadPdfImage(String fileName) async {
    try {
      final file = await widget.storage.getAssetFile(_notebook.id, fileName);
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame().whenComplete(codec.dispose);
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _pdfImageCache[fileName] = frame.image;
        if (_pdfImageCache.length > 8) {
          final start = math.min(_firstVisible, math.max(0, _currentPageIndex - 2));
          final end = math.max(
            _lastVisible,
            math.min(_notebook.pages.length - 1, _currentPageIndex + 3),
          );
          final nearby = start <= end
              ? _notebook.pages
                  .sublist(start, end + 1)
                  .map((p) => p.pdfBackgroundFile)
                  .toSet()
              : const <String?>{};
          final stale = _pdfImageCache.keys.firstWhere(
            (name) => !nearby.contains(name),
            orElse: () => _pdfImageCache.keys.first,
          );
          final image = _pdfImageCache.remove(stale)!;
          WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
        }
      });
    } catch (_) {
      if (mounted) _showBanner('Could not display a PDF page.');
    } finally {
      _loadingPdfFiles.remove(fileName);
    }
  }

  void _showBanner(String msg) {
    _statusBannerTimer?.cancel();
    setState(() => _statusBanner = msg);
    _statusBannerTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _statusBanner = null);
    });
  }

  final _pageLinks = PageLinks();
  final _removedAssets = <String>{};

  void _replacePages(List<NotePage> pages) {
    final before = _notebook.pages;
    final oldId = before[_currentPageIndex].id;
    var structural = before.length != pages.length;
    final pagesById = {for (final page in pages) page.id: page};
    for (final (i, p) in before.indexed) {
      if (i < pages.length && identical(p, pages[i])) continue;
      if (i >= pages.length ||
          pages[i].id != p.id ||
          pages[i].width != p.width ||
          pages[i].height != p.height) {
        structural = true;
      }
      if (!p.deferred) {
        final remaining = pagesById[p.id];
        for (final image in p.images) {
          if (remaining == null ||
              !remaining.images.any(
                (item) => item.imageFileName == image.imageFileName,
              )) {
            _removedAssets.add(image.imageFileName);
          }
        }
        if (p.pdfBackgroundFile != null &&
            p.pdfBackgroundFile != remaining?.pdfBackgroundFile) {
          _removedAssets.add(widget.storage.sourceAsset(p.pdfBackgroundFile!));
        }
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!structural) {
      _notebook = _notebook.copyWith(pages: pages, updatedAtMs: now);
      return;
    }
    if (_hasLassoSelection) {
      final selectedId = before[_lassoPageIndex].id;
      final moved = pages.indexWhere((p) => p.id == selectedId);
      if (moved < 0) {
        _clearLassoSelection();
      } else {
        _lassoPageIndex = moved;
      }
    }
    _notebook = _pageLinks.apply(_notebook, pages).copyWith(updatedAtMs: now);
    _layoutPages();
    final index = pages.indexWhere((p) => p.id == oldId);
    _currentPageIndex = index < 0
        ? _currentPageIndex.clamp(0, pages.length - 1)
        : index;
    _pageIndexNotifier.value = _currentPageIndex;
  }

  void _pushUndoSnapshot() {
    _undoStack.add(List<NotePage>.from(_notebook.pages));
    if (_undoStack.length > 60) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  Future<void> _checkLearning(Future<bool> result) async {
    if (!await result && mounted) {
      _showBanner('Note updated. Capitalization could not be saved for future use.');
    }
  }

  void _learnEdit(List<InkStroke> ink, String before, String after,
      {bool learnShapes = true}) {
    if (_undoStack.isEmpty) return;
    final edit = CaseEdit();
    _caseHistory[_undoStack.last] = edit;
    unawaited(_checkLearning(widget.ocrService.learnCaseCorrection(
      ink, before, after, edit: edit, learnShapes: learnShapes,
    )));
  }

  void _restoreLearning(List<NotePage> from, List<NotePage> to, bool redo) {
    final edit = _caseHistory[from];
    if (edit == null) return;
    _caseHistory[to] = edit;
    unawaited(_checkLearning(widget.ocrService.restoreCaseEdit(edit, redo: redo)));
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _invalidateLiveTransforms();
    _redoStack.add(List<NotePage>.from(_notebook.pages));
    final prev = _undoStack.removeLast();
    _restoreLearning(prev, _redoStack.last, false);
    _clearLassoSelection();
    setState(() {
      _replacePages(prev);
    });
    _pagesNotifier.value = _notebook.pages;
    _pageIndexNotifier.value = _currentPageIndex;
    _scheduleSave();
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _invalidateLiveTransforms();
    _undoStack.add(List<NotePage>.from(_notebook.pages));
    final next = _redoStack.removeLast();
    _restoreLearning(next, _undoStack.last, true);
    _clearLassoSelection();
    setState(() {
      _replacePages(next);
    });
    _pagesNotifier.value = _notebook.pages;
    _pageIndexNotifier.value = _currentPageIndex;
    _scheduleSave();
  }

  void _updatePages(List<NotePage> pages, {bool recordUndo = true}) {
    if (recordUndo) {
      _pushUndoSnapshot();
    }
    setState(() {
      _replacePages(pages);
    });
    _pagesNotifier.value = _notebook.pages;
    _scheduleSave();
  }

  void _updateSinglePage(
    int index,
    NotePage updated, {
    bool recordUndo = true,
  }) {
    if (index < 0 || index >= _notebook.pages.length) return;
    final list = List<NotePage>.from(_notebook.pages);
    // Drop the handwriting search text when the last ink is erased.
    list[index] = updated.strokes.isEmpty && list[index].strokes.isNotEmpty
        ? updated.copyWith(ocrText: '')
        : updated;
    _updatePages(list, recordUndo: recordUndo);
  }

  void _scheduleSave() {
    // Continuous editing must not postpone every save until the user stops.
    _saveDeadline ??= Timer(const Duration(seconds: 5), _flushSave);
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 450), () {
      _flushSave();
    });
  }

  bool _leaving = false;
  final _audioKey = GlobalKey<AudioRecorderBarState>();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.detached) &&
        !_leaving &&
        (_saveDebounce?.isActive == true || _saveDeadline?.isActive == true)) {
      unawaited(_flushSave());
    }
  }

  Future<void> _leaveEditor() async {
    if (_leaving) return;
    _leaving = true;
    try {
      if (!await (_audioKey.currentState?.finishRecording() ??
              Future.value(true)) ||
          !mounted) {
        return;
      }
      await _flushLiveHandwritingTransform();
      if (!mounted || !await _flushSave() || !mounted) return;
      if (_saveDebounce?.isActive == true ||
          _livePendingStrokeIds.isNotEmpty ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      unawaited(
        widget.storage.collectRemovedAssets(_notebook.id, {..._removedAssets}),
      );
      Navigator.pop(context, _notebook);
    } finally {
      _leaving = false;
    }
  }

  Future<bool> _flushSave() async {
    _saveDeadline?.cancel();
    _saveDeadline = null;
    _saveDebounce?.cancel();
    final nb = _notebook.copyWith(lastOpenedPage: _currentPageIndex);
    _notebook = nb;
    try {
      await widget.storage.saveNotebook(nb);
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: const Text(
                'Save failed. Check free space and retry before leaving.',
              ),
              action: SnackBarAction(
                label: 'Retry',
                onPressed: () {
                  if (mounted) _flushSave();
                },
              ),
            ),
          );
      }
      return false;
    }
  }

  bool get _hasLassoSelection =>
      _selStrokes.isNotEmpty ||
      _selShapes.isNotEmpty ||
      _selTexts.isNotEmpty ||
      _selStickies.isNotEmpty ||
      _selImages.isNotEmpty ||
      _selTapes.isNotEmpty;

  void _clearLassoSelection() {
    _lassoPolygon.clear();
    _selStrokes = {};
    _selShapes = {};
    _selTexts = {};
    _selStickies = {};
    _selImages = {};
    _selTapes = {};
    _lassoDelta = Offset.zero;
    _isDraggingLasso = false;
  }

  Rect? _lassoSelectionBounds({bool preview = true}) {
    if (!_hasLassoSelection || _lassoPageIndex >= _notebook.pages.length) {
      return null;
    }
    final page = _notebook.pages[_lassoPageIndex];
    Rect? acc;
    void addRect(Rect r) => acc = acc == null ? r : acc!.expandToInclude(r);
    for (final s in page.strokes) {
      if (_selStrokes.contains(s.id)) addRect(s.bounds);
    }
    for (final s in page.shapes) {
      if (_selShapes.contains(s.id)) addRect(s.bounds);
    }
    for (final t in page.textBoxes) {
      if (_selTexts.contains(t.id)) addRect(t.rect);
    }
    for (final s in page.stickyNotes) {
      if (_selStickies.contains(s.id)) addRect(s.rect);
    }
    for (final i in page.images) {
      if (_selImages.contains(i.id)) addRect(i.rect);
    }
    for (final tp in page.tapes) {
      if (_selTapes.contains(tp.id)) addRect(tp.rect);
    }
    return preview ? acc?.shift(_lassoDelta).inflate(14) : acc;
  }

  // -------------------- Pointer & Gesture Pipeline --------------------

  bool get _allowElementInteraction =>
      !_activeTool.isInkTool &&
      !_activeTool.isEraser &&
      _activeTool != PenToolType.shape;

  bool _isWorldPointOnInteractiveWidget(Offset worldPt) {
    // Check "+ Add New Page" button bounds at bottom of world
    final addBtnRect = Rect.fromLTWH(
      (_worldWidth - 260) * 0.5,
      _worldHeight - 110,
      260,
      48,
    ).inflate(8);
    if (addBtnRect.contains(worldPt)) return true;

    final pageIdx = _hitTestPageIndex(worldPt);
    if (pageIdx == null) return false;
    final page = _notebook.pages[pageIdx];
    final localPt = worldPt - _pageRectInWorld(pageIdx).topLeft;

    if (!_allowElementInteraction && !_studyMode) return false;

    if (_allowElementInteraction && _selectedPageId == page.id &&
        _selectedElementId != null) {
      Rect? selRect;
      for (final img in page.images) {
        if (img.id == _selectedElementId) selRect = img.rect;
      }
      for (final tb in page.textBoxes) {
        if (tb.id == _selectedElementId) selRect = tb.rect;
      }
      for (final conv in page.conversions) {
        if (conv.selectionId == _selectedElementId) {
          selRect = conv.boundsIn(page.strokes);
        }
      }
      for (final sn in page.stickyNotes) {
        if (sn.id == _selectedElementId) selRect = sn.rect;
      }
      for (final tp in page.tapes) {
        if (tp.id == _selectedElementId) selRect = tp.rect;
      }
      if (selRect != null) {
        // Selected element body, floating action chip above/below, and resize handle
        final expanded = Rect.fromLTRB(
          selRect.left - 18,
          selRect.top - 48,
          math.max(selRect.right + 22, selRect.left + 230),
          selRect.bottom + 48,
        );
        if (expanded.contains(localPt)) return true;
      }
    }

    if (_studyMode || _allowElementInteraction) {
      for (final tp in page.tapes) {
        if (tp.rect.contains(localPt)) return true;
      }
    }
    if (_allowElementInteraction) {
      for (final tb in page.textBoxes) {
        if (tb.rect.contains(localPt)) return true;
      }
      for (final conv in page.conversions) {
        final bounds = conv.boundsIn(page.strokes);
        if (bounds != null && bounds.contains(localPt)) return true;
      }
      for (final sn in page.stickyNotes) {
        if (sn.rect.contains(localPt)) return true;
      }
      for (final img in page.images) {
        if (img.rect.contains(localPt)) return true;
      }
    }
    return false;
  }

  void _handlePointerDown(PointerDownEvent event) {
    _activePointers[event.pointer] = event.localPosition;

    if (_activePointers.length >= 2) {
      // Cancel accidental touch dot when 2nd finger lands for pinch/scroll.
      if (_drawingPointerId != null) {
        final elapsed = DateTime.now().millisecondsSinceEpoch - _strokeStartMs;
        if (elapsed < 160) {
          _cancelActiveDrawing();
        } else {
          _finishActiveDrawing();
          _drawingPointerId = null;
        }
      }
      _panPointerId = null;
      _startTwoFingerTransform();
      return;
    }

    if (_isTwoFingerGesture) return;

    final world = _viewportToWorld(event.localPosition);

    // 1-finger pan when Hand/Pan tool OR Palm Rejection blocks finger touch
    final isTouchBlocked =
        _settings.palmRejection && event.kind == PointerDeviceKind.touch;
    if (_activeTool == PenToolType.pan || isTouchBlocked) {
      _pointerDownOnInteractiveWidget = _isWorldPointOnInteractiveWidget(world);
      if (!_pointerDownOnInteractiveWidget) {
        _panPointerId = event.pointer;
        _panPointerStartPos = event.localPosition;
        _panPointerMoved = false;
      } else {
        _panPointerId = null;
      }
      return;
    }

    // Even in ink/tool mode, let taps on "+ Add New Page" or existing elements pass to them.
    if ((_allowElementInteraction || _studyMode) &&
        _isWorldPointOnInteractiveWidget(world)) {
      _pointerDownOnInteractiveWidget = true;
      _panPointerId = null;
      return;
    }

    final pageIdx = _hitTestPageIndex(world);
    if (pageIdx == null || _notebook.pages[pageIdx].deferred) return;

    final pageTopLeft = _pageRectInWorld(pageIdx).topLeft;
    final localPt = world - pageTopLeft;

    _drawingPointerId = event.pointer;
    _drawingPageIndex = pageIdx;
    _strokeStartMs = DateTime.now().millisecondsSinceEpoch;
    _currentPageIndex = pageIdx;
    _pageIndexNotifier.value = pageIdx;
    _effectivePointerTool = event.kind == PointerDeviceKind.invertedStylus
        ? PenToolType.eraserStroke
        : _activeTool;

    _onToolDown(pageIdx, localPt, event);
  }

  void _handlePointerMove(PointerMoveEvent event) {
    _activePointers[event.pointer] = event.localPosition;

    if (_activePointers.length >= 2 || _isTwoFingerGesture) {
      _updateTwoFingerTransform();
      return;
    }

    if (_elementInteractionActive || _pointerDownOnInteractiveWidget) {
      return;
    }

    final isTouchBlocked =
        _settings.palmRejection && event.kind == PointerDeviceKind.touch;
    if ((_activeTool == PenToolType.pan || isTouchBlocked) &&
        _drawingPointerId == null &&
        _panPointerId == event.pointer) {
      if (!_panPointerMoved && _panPointerStartPos != null) {
        if ((event.localPosition - _panPointerStartPos!).distance < 4.0) {
          return;
        }
        _panPointerMoved = true;
      }
      _applyPanDelta(event.localDelta);
      return;
    }

    if (event.pointer != _drawingPointerId) return;
    if (_drawingPageIndex < 0 || _drawingPageIndex >= _notebook.pages.length) {
      return;
    }
    final world = _viewportToWorld(event.localPosition);
    final localPt = world - _pageRectInWorld(_drawingPageIndex).topLeft;
    _onToolMove(_drawingPageIndex, localPt, event);
  }

  void _handlePointerUp(PointerEvent event) {
    _activePointers.remove(event.pointer);
    if (_isTwoFingerGesture) {
      if (_activePointers.length < 2) {
        _isTwoFingerGesture = false;
        _updateCurrentPageFromViewport();
        _preloadVisiblePdfPages();
      }
      return;
    }

    if (_panPointerId == event.pointer) {
      final tool = _activeTool;
      final isTapWithoutDrag =
          !_panPointerMoved &&
          !_pointerDownOnInteractiveWidget &&
          !_elementInteractionActive;
      if (isTapWithoutDrag &&
          (tool == PenToolType.stickyNote || tool == PenToolType.text)) {
        final world = _viewportToWorld(event.localPosition);
        final pageIdx = _hitTestPageIndex(world);
        if (pageIdx != null && !_notebook.pages[pageIdx].deferred) {
          final localPt = world - _pageRectInWorld(pageIdx).topLeft;
          _currentPageIndex = pageIdx;
          _pageIndexNotifier.value = pageIdx;
          _placeTextOrSticky(pageIdx, localPt, tool);
        }
      } else if (isTapWithoutDrag && _selectedElementId != null) {
        setState(() => _selectedElementId = null);
      }
      _panPointerId = null;
      _panPointerStartPos = null;
      _panPointerMoved = false;
    }

    if (_activePointers.isEmpty) {
      _pointerDownOnInteractiveWidget = false;
      _elementInteractionActive = false;
    }

    if (event.pointer == _drawingPointerId) {
      _finishActiveDrawing();
      _drawingPointerId = null;
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    _activePointers.remove(event.pointer);
    if (_isTwoFingerGesture && _activePointers.length < 2) {
      _isTwoFingerGesture = false;
      _updateCurrentPageFromViewport();
      _preloadVisiblePdfPages();
    }

    if (_panPointerId == event.pointer) {
      _panPointerId = null;
      _panPointerStartPos = null;
      _panPointerMoved = false;
    }

    if (_activePointers.isEmpty) {
      _pointerDownOnInteractiveWidget = false;
      _elementInteractionActive = false;
    }

    if (event.pointer == _drawingPointerId) {
      _cancelActiveDrawing();
    }
  }

  void _startTwoFingerTransform() {
    if (_activePointers.length < 2) return;
    final pts = _activePointers.values.take(2).toList();
    _isTwoFingerGesture = true;
    _gestureStartFocal = (pts[0] + pts[1]) * 0.5;
    _gestureStartSpan = math.max(12.0, (pts[1] - pts[0]).distance);
    _gestureStartScale = _scale;
    _gestureStartPan = _pan;
  }

  void _updateTwoFingerTransform() {
    if (_activePointers.length < 2) return;
    final pts = _activePointers.values.take(2).toList();
    final focal = (pts[0] + pts[1]) * 0.5;
    final span = math.max(12.0, (pts[1] - pts[0]).distance);
    final newScale = (_gestureStartScale * (span / _gestureStartSpan)).clamp(
      0.35,
      4.5,
    );
    final worldFocal =
        (_gestureStartFocal - _gestureStartPan) / _gestureStartScale;
    final nextPan = focal - worldFocal * newScale;
    setState(() {
      _scale = newScale;
      _pan = _clampPan(nextPan, newScale);
    });
  }

  void _applyPanDelta(Offset delta) {
    setState(() {
      _pan = _clampPan(_pan + delta, _scale);
    });
    _updateCurrentPageFromViewport();
    _preloadVisiblePdfPages();
  }

  Offset _clampPan(Offset pan, double scale) {
    final contentW = _worldWidth * scale;
    final contentH = _worldHeight * scale;
    final rawMinX = math.min(
      -contentW + 120,
      _viewportSize.width - contentW - 60,
    );
    final rawMaxX = math.max(60.0, _viewportSize.width - 120);
    final rawMinY = -contentH + 160;
    final rawMaxY = _viewportSize.height - 140;
    final minX = math.min(rawMinX, rawMaxX);
    final maxX = math.max(rawMinX, rawMaxX);
    final minY = math.min(rawMinY, rawMaxY);
    final maxY = math.max(rawMinY, rawMaxY);
    return Offset(pan.dx.clamp(minX, maxX), pan.dy.clamp(minY, maxY));
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      // Mouse wheel / trackpad pan
      if (event.scrollDelta != Offset.zero) {
        _applyPanDelta(Offset(-event.scrollDelta.dx, -event.scrollDelta.dy));
      }
    } else if (event is PointerScaleEvent) {
      final newScale = (_scale * event.scale).clamp(0.35, 4.5);
      final worldFocal = (event.localPosition - _pan) / _scale;
      setState(() {
        _scale = newScale;
        _pan = _clampPan(event.localPosition - worldFocal * newScale, newScale);
      });
    }
  }

  // -------------------- Tool Logic --------------------

  void _onToolDown(int pageIdx, Offset localPt, PointerDownEvent event) {
    final tool = _effectivePointerTool ?? _activeTool;
    _snappedCurrentStroke = false;
    _selectedElementId = null;

    if (tool != PenToolType.lasso && _hasLassoSelection) {
      _clearLassoSelection();
    }

    switch (tool) {
      case PenToolType.ballpoint:
      case PenToolType.fountain:
      case PenToolType.brush:
      case PenToolType.pencil:
      case PenToolType.highlighter:
        if (tool != PenToolType.highlighter &&
            _liveHandwritingStyle != null &&
            _livePendingStrokeIds.isNotEmpty) {
          _liveTransformTimer?.cancel();
          if (_livePendingPageId != _notebook.pages[pageIdx].id) {
            unawaited(_flushLiveHandwritingTransform());
          }
        }
        final p = StrokePoint(
          x: localPt.dx,
          y: localPt.dy,
          pressure: event.pressure > 0 ? event.pressure : 0.5,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        );
        _snapAnchor = event.localPosition;
        _snapAnchorIndex = 0;
        _resetHoldSnapTimer();
        setState(() {
          _livePoints = [p];
          _activeStroke = InkStroke(
            id: _uuid.v4(),
            tool: tool,
            colorValue: _activeColor,
            width: _activeWidth,
          opacity: _activeOpacity,
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
            points: [p],
          );
        });
        break;

      case PenToolType.laser:
        _laserClearTimer?.cancel();
        setState(() {
          _laserPageIndex = pageIdx;
          _laserPoints
            ..clear()
            ..add(StrokePoint(x: localPt.dx, y: localPt.dy));
        });
        break;

      case PenToolType.eraserStroke:
      case PenToolType.eraserPartial:
        _eraserUndoPushed = false;
        _eraserPath
          ..clear()
          ..add(localPt);
        setState(() {
          _eraserPageIndex = pageIdx;
          _eraserCursor = localPt;
        });
        _applyEraserAt(pageIdx, tool);
        break;

      case PenToolType.shape:
        _shapeStart = localPt;
        setState(() {
          _activeShape = ShapeElement(
            id: _uuid.v4(),
            kind: _activeShapeKind,
            x1: localPt.dx,
            y1: localPt.dy,
            x2: localPt.dx,
            y2: localPt.dy,
            strokeColorValue: _activeColor,
            strokeWidth: _activeWidth,
          );
        });
        break;

      case PenToolType.tape:
        _shapeStart = localPt;
        setState(() {
          _activeShape = ShapeElement(
            id: _uuid.v4(),
            kind: ShapeKind.rectangle,
            x1: localPt.dx,
            y1: localPt.dy,
            x2: localPt.dx + 140,
            y2: localPt.dy + 34,
            strokeColorValue: 0xFF6366F1,
            fillColorValue: 0xAA6366F1,
            strokeWidth: 2,
          );
        });
        break;

      case PenToolType.lasso:
        final selRect = _lassoSelectionBounds();
        if (_hasLassoSelection &&
            _lassoPageIndex == pageIdx &&
            selRect != null &&
            selRect.contains(localPt)) {
          _isDraggingLasso = true;
          _lastLassoDragWorld = localPt;
        } else {
          _clearLassoSelection();
          setState(() {
            _lassoPageIndex = pageIdx;
            _lassoPolygon.add(localPt);
          });
        }
        break;

      case PenToolType.text:
      case PenToolType.stickyNote:
        _placeTextOrSticky(pageIdx, localPt, tool);
        break;

      case PenToolType.pan:
        break;
    }
  }

  void _placeTextOrSticky(int pageIdx, Offset localPt, PenToolType tool) {
    final page = _notebook.pages[pageIdx];
    if (tool == PenToolType.text) {
      final tb = TextElement(
        id: _uuid.v4(),
        x: localPt.dx.clamp(12.0, math.max(12.0, page.width - 220)),
        y: localPt.dy.clamp(12.0, math.max(12.0, page.height - 90)),
        colorValue: page.paperColor.defaultInkColor.toARGB32(),
        text: '',
      );
      _updateSinglePage(
        pageIdx,
        page.copyWith(textBoxes: [...page.textBoxes, tb]),
      );
      setState(() {
        _selectedPageId = page.id;
        _selectedElementId = tb.id;
        _activeTool = PenToolType.pan;
      });
      return;
    }

    if (tool == PenToolType.stickyNote) {
      final sn = StickyNoteElement(
        id: _uuid.v4(),
        x: localPt.dx.clamp(12.0, math.max(12.0, page.width - 220)),
        y: localPt.dy.clamp(12.0, math.max(12.0, page.height - 200)),
        text: '',
      );
      _updateSinglePage(
        pageIdx,
        page.copyWith(stickyNotes: [...page.stickyNotes, sn]),
      );
      setState(() {
        _selectedPageId = page.id;
        _selectedElementId = sn.id;
        _activeTool = PenToolType.pan;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || pageIdx >= _notebook.pages.length) return;
        final liveNote = _notebook.pages[pageIdx].stickyNotes
            .where((e) => e.id == sn.id)
            .firstOrNull;
        if (liveNote == null) return;
        PageElementsLayer.openStickyEditorDialog(
          context,
          stickyNote: liveNote,
          onEditBegin: _pushUndoSnapshot,
          onUpdateStickyNote: (updated, {bool recordUndo = true}) {
            if (pageIdx < 0 || pageIdx >= _notebook.pages.length) return;
            final curPage = _notebook.pages[pageIdx];
            _updateSinglePage(
              pageIdx,
              curPage.copyWith(
                stickyNotes: curPage.stickyNotes
                    .map((e) => e.id == updated.id ? updated : e)
                    .toList(),
              ),
              recordUndo: recordUndo,
            );
          },
        );
      });
    }
  }

  void _onToolMove(int pageIdx, Offset localPt, PointerMoveEvent event) {
    final tool = _effectivePointerTool ?? _activeTool;

    if (tool.isInkTool && tool != PenToolType.laser) {
      if (_snappedCurrentStroke || _activeStroke == null) return;
      final pt = StrokePoint(
        x: localPt.dx,
        y: localPt.dy,
        pressure: event.pressure > 0 ? event.pressure : 0.5,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
      );
      if (_snapAnchor == null ||
          (event.localPosition - _snapAnchor!).distance > _holdSlop ||
          (_holdSnapTimer != null && !_holdSnapTimer!.isActive)) {
        _snapAnchor = event.localPosition;
        _snapAnchorIndex = _livePoints.length;
        _resetHoldSnapTimer();
      }
      setState(() => _livePoints.add(pt));
      return;
    }

    if (tool == PenToolType.laser) {
      setState(() {
        _laserPoints.add(StrokePoint(x: localPt.dx, y: localPt.dy));
        if (_laserPoints.length > 45) {
          _laserPoints.removeAt(0);
        }
      });
      return;
    }

    if (tool.isEraser) {
      _eraserPath.add(localPt);
      setState(() => _eraserCursor = localPt);
      _applyEraserAt(pageIdx, tool);
      if (_eraserPath.length > 10) {
        _eraserPath.removeRange(0, _eraserPath.length - 4);
      }
      return;
    }

    if (tool == PenToolType.shape &&
        _shapeStart != null &&
        _activeShape != null) {
      setState(() {
        _activeShape = _activeShape!.copyWith(x2: localPt.dx, y2: localPt.dy);
      });
      return;
    }

    if (tool == PenToolType.tape &&
        _shapeStart != null &&
        _activeShape != null) {
      if ((localPt - _shapeStart!).distance < 6.0) return;
      setState(() {
        _activeShape = _activeShape!.copyWith(x2: localPt.dx, y2: localPt.dy);
      });
      return;
    }

    if (tool == PenToolType.lasso) {
      if (_isDraggingLasso && _lastLassoDragWorld != null) {
        final d = localPt - _lastLassoDragWorld!;
        setState(() {
          final r = _lassoSelectionBounds(preview: false);
          if (r == null) return;
          final page = _notebook.pages[pageIdx];
          // Exclude the selection halo. Allow already overhanging items to
          // move inward without jumping when the drag starts.
          final next = _lassoDelta + d;
          _lassoDelta = Offset(
            next.dx.clamp(
              math.min(0.0, -r.left),
              math.max(0.0, page.width - r.right),
            ),
            next.dy.clamp(
              math.min(0.0, -r.top),
              math.max(0.0, page.height - r.bottom),
            ),
          );
          _lastLassoDragWorld = localPt;
        });
      } else {
        setState(() => _lassoPolygon.add(localPt));
      }
    }
  }

  void _cancelActiveDrawing() {
    if (_livePendingStrokeIds.isNotEmpty) _scheduleLiveTransform();
    _holdSnapTimer?.cancel();
    _drawingPointerId = null;
    setState(() {
      _activeStroke = null;
      _livePoints = [];
      _activeShape = null;
      _shapeStart = null;
      _eraserCursor = null;
      _eraserPageIndex = null;
      _eraserPath.clear();
      _eraserUndoPushed = false;
      _lassoPolygon.clear();
      _isDraggingLasso = false;
      _lassoDelta = Offset.zero;
      _lastLassoDragWorld = null;
    });
  }

  void _finishActiveDrawing() {
    _holdSnapTimer?.cancel();
    final tool = _effectivePointerTool ?? _activeTool;
    final pageIdx = _drawingPageIndex;
    if (pageIdx < 0 || pageIdx >= _notebook.pages.length) return;
    final page = _notebook.pages[pageIdx];

    if (tool.isInkTool && tool != PenToolType.laser) {
      final stroke = _activeStroke?.copyWith(points: _livePoints);
      setState(() {
        _activeStroke = null;
        _livePoints = [];
      });
      if (stroke != null &&
          stroke.points.isNotEmpty &&
          !_snappedCurrentStroke) {
        _updateSinglePage(
          pageIdx,
          page.copyWith(strokes: [...page.strokes, stroke]),
        );
        if (_liveHandwritingStyle != null && tool != PenToolType.highlighter) {
          _queueLiveHandwritingStroke(pageIdx, stroke);
        }
      }
      return;
    }

    if (tool == PenToolType.laser) {
      _laserClearTimer?.cancel();
      _laserClearTimer = Timer(const Duration(milliseconds: 1200), () {
        if (mounted) {
          setState(() {
            _laserPoints.clear();
            _laserPageIndex = null;
          });
        }
      });
      return;
    }

    if (tool.isEraser) {
      setState(() {
        _eraserCursor = null;
        _eraserPageIndex = null;
      });
      _eraserPath.clear();
      _eraserUndoPushed = false;
      return;
    }

    if (tool == PenToolType.shape && _activeShape != null) {
      final shape = _activeShape!;
      setState(() {
        _activeShape = null;
        _shapeStart = null;
      });
      if ((shape.x2 - shape.x1).abs() > 6 || (shape.y2 - shape.y1).abs() > 6) {
        _updateSinglePage(
          pageIdx,
          page.copyWith(shapes: [...page.shapes, shape]),
        );
      }
      return;
    }

    if (tool == PenToolType.tape && _activeShape != null) {
      final rect = _activeShape!.bounds;
      setState(() {
        _activeShape = null;
        _shapeStart = null;
      });
      final tape = RecallTapeElement(
        id: _uuid.v4(),
        x: rect.left,
        y: rect.top,
        width: math.max(90.0, rect.width),
        height: math.max(28.0, rect.height),
        colorValue: 0xFF6366F1,
      );
      _updateSinglePage(pageIdx, page.copyWith(tapes: [...page.tapes, tape]));
      return;
    }

    if (tool == PenToolType.lasso) {
      if (_isDraggingLasso) {
        _commitLassoTranslation();
        _isDraggingLasso = false;
        _lastLassoDragWorld = null;
      } else if (_lassoPolygon.length >= 3) {
        _computeLassoSelection(pageIdx);
      } else {
        setState(() => _lassoPolygon.clear());
      }
    }
  }

  void _resetHoldSnapTimer() {
    _holdSnapTimer?.cancel();
    if (!_settings.shapeHoldSnap || _liveHandwritingStyle != null) return;
    _holdSnapTimer = Timer(const Duration(milliseconds: 1200), _tryHoldSnap);
  }

  void _tryHoldSnap() {
    final stroke = _activeStroke;
    if (!mounted ||
        stroke == null ||
        _drawingPointerId == null ||
        !_settings.shapeHoldSnap ||
        _liveHandwritingStyle != null) {
      return;
    }
    // Repeated position reports during a hold can inflate path length or
    // overweight one corner. Keep the endpoint and leave raw ink untouched.
    final points = _livePoints;
    final path = _snapAnchorIndex < points.length - 1
        ? [...points.take(_snapAnchorIndex + 1), points.last]
        : points;
    final result = ShapeRecognizer.recognize(
      points: path,
      tool: stroke.tool,
      colorValue: stroke.colorValue,
      width: stroke.width,
      opacity: stroke.opacity,
      id: _uuid.v4(),
    );
    if (!result.matched) return;

    final pageIdx = _drawingPageIndex;
    if (pageIdx < 0 || pageIdx >= _notebook.pages.length) return;
    final page = _notebook.pages[pageIdx];

    _snappedCurrentStroke = true;
    setState(() {
      _activeStroke = null;
      _livePoints = [];
    });
    if (result.stroke != null) {
      _updateSinglePage(
        pageIdx,
        page.copyWith(strokes: [...page.strokes, result.stroke!]),
      );
      _showBanner('Snapped to straight line');
    } else if (result.shape != null) {
      _updateSinglePage(
        pageIdx,
        page.copyWith(shapes: [...page.shapes, result.shape!]),
      );
      _showBanner('Snapped to ${result.shape!.kind.label}');
    }
  }

  void _applyEraserAt(int pageIdx, PenToolType tool) {
    if (pageIdx < 0 || pageIdx >= _notebook.pages.length) return;
    final page = _notebook.pages[pageIdx];
    final radius = _settings.eraserRadius;
    bool changed = false;

    final remainingText = page.textBoxes
        .where(
          (box) => !StrokeUtils.erasesConvertedText(box, _eraserPath, radius),
        )
        .toList();
    if (remainingText.length != page.textBoxes.length) {
      changed = true;
      if (_selectedElementId != null &&
          !remainingText.any((b) => b.id == _selectedElementId)) {
        _selectedElementId = null;
      }
    }

    final remainingShapes = <ShapeElement>[];
    for (final sh in page.shapes) {
      if (StrokeUtils.shapeIntersectsEraser(sh, _eraserPath, radius)) {
        changed = true;
      } else {
        remainingShapes.add(sh);
      }
    }

    final remainingStrokes = <InkStroke>[];
    for (final st in page.strokes) {
      if (tool == PenToolType.eraserStroke) {
        if (StrokeUtils.strokeIntersectsEraser(st, _eraserPath, radius)) {
          changed = true;
        } else {
          remainingStrokes.add(st);
        }
      } else {
        final split = StrokeUtils.erasePartialFromStroke(
          stroke: st,
          eraserPoints: _eraserPath,
          eraserRadius: radius,
          nextId: _uuid.v4,
        );
        if (split.length != 1 || !identical(split.first, st)) {
          changed = true;
        }
        remainingStrokes.addAll(split);
      }
    }

    if (changed) {
      if (!_eraserUndoPushed) {
        _pushUndoSnapshot();
        _eraserUndoPushed = true;
      }
      _updateSinglePage(
        pageIdx,
        page.copyWith(
          strokes: remainingStrokes,
          shapes: remainingShapes,
          textBoxes: remainingText,
        ),
        recordUndo: false,
      );
    }
  }

  void _computeLassoSelection(int pageIdx) {
    final page = _notebook.pages[pageIdx];
    final poly = List<Offset>.from(_lassoPolygon);
    final strokes = <String>{};
    final shapes = <String>{};
    final texts = <String>{};
    final stickies = <String>{};
    final images = <String>{};
    final tapes = <String>{};

    for (final s in page.strokes) {
      if (StrokeUtils.isStrokeInsideLasso(s, poly)) strokes.add(s.id);
    }
    for (final s in page.shapes) {
      if (StrokeUtils.isPointInPolygon(s.bounds.center, poly)) shapes.add(s.id);
    }
    for (final t in page.textBoxes) {
      if (StrokeUtils.isPointInPolygon(t.rect.center, poly)) texts.add(t.id);
    }
    for (final s in page.stickyNotes) {
      if (StrokeUtils.isPointInPolygon(s.rect.center, poly)) stickies.add(s.id);
    }
    for (final i in page.images) {
      if (StrokeUtils.isPointInPolygon(i.rect.center, poly)) images.add(i.id);
    }
    for (final tp in page.tapes) {
      if (StrokeUtils.isPointInPolygon(tp.rect.center, poly)) tapes.add(tp.id);
    }

    setState(() {
      _lassoPolygon.clear();
      _lassoPageIndex = pageIdx;
      _selStrokes = strokes;
      _selShapes = shapes;
      _selTexts = texts;
      _selStickies = stickies;
      _selImages = images;
      _selTapes = tapes;
      _lassoDelta = Offset.zero;
    });
  }

  void _commitLassoTranslation() {
    if (_lassoDelta == Offset.zero ||
        _lassoPageIndex >= _notebook.pages.length) {
      return;
    }
    final d = _lassoDelta;
    final page = _notebook.pages[_lassoPageIndex];
    final updated = page.copyWith(
      strokes: page.strokes
          .map((s) => _selStrokes.contains(s.id) ? s.translate(d.dx, d.dy) : s)
          .toList(),
      shapes: page.shapes
          .map((s) => _selShapes.contains(s.id) ? s.translate(d.dx, d.dy) : s)
          .toList(),
      textBoxes: page.textBoxes
          .map(
            (t) => _selTexts.contains(t.id)
                ? t.copyWith(x: t.x + d.dx, y: t.y + d.dy)
                : t,
          )
          .toList(),
      stickyNotes: page.stickyNotes
          .map(
            (s) => _selStickies.contains(s.id)
                ? s.copyWith(x: s.x + d.dx, y: s.y + d.dy)
                : s,
          )
          .toList(),
      images: page.images
          .map(
            (i) => _selImages.contains(i.id)
                ? i.copyWith(x: i.x + d.dx, y: i.y + d.dy)
                : i,
          )
          .toList(),
      tapes: page.tapes
          .map(
            (tp) => _selTapes.contains(tp.id)
                ? tp.copyWith(x: tp.x + d.dx, y: tp.y + d.dy)
                : tp,
          )
          .toList(),
    );
    _lassoDelta = Offset.zero;
    _updateSinglePage(_lassoPageIndex, updated);
  }

  void _deleteLassoSelection() {
    if (!_hasLassoSelection || _lassoPageIndex >= _notebook.pages.length) {
      return;
    }
    final page = _notebook.pages[_lassoPageIndex];
    final remainingStrokes = page.strokes
        .where((s) => !_selStrokes.contains(s.id))
        .toList();
    _updateSinglePage(
      _lassoPageIndex,
      page.copyWith(
        strokes: remainingStrokes,
        shapes: page.shapes.where((s) => !_selShapes.contains(s.id)).toList(),
        textBoxes: page.textBoxes
            .where((t) => !_selTexts.contains(t.id))
            .toList(),
        stickyNotes: page.stickyNotes
            .where((s) => !_selStickies.contains(s.id))
            .toList(),
        images: page.images.where((i) => !_selImages.contains(i.id)).toList(),
        tapes: page.tapes.where((t) => !_selTapes.contains(t.id)).toList(),
      ),
    );
    setState(_clearLassoSelection);
  }

  void _scaleLassoSelection(double factor) {
    final bounds = _lassoSelectionBounds();
    if (bounds == null || _lassoPageIndex >= _notebook.pages.length) return;
    final center = bounds.center;
    final page = _notebook.pages[_lassoPageIndex];
    _updateSinglePage(
      _lassoPageIndex,
      page.copyWith(
        strokes: page.strokes
            .map(
              (s) => _selStrokes.contains(s.id)
                  ? s.scaleAround(center, factor, factor)
                  : s,
            )
            .toList(),
        shapes: page.shapes.map((s) {
          if (!_selShapes.contains(s.id)) return s;
          return s.copyWith(
            x1: center.dx + (s.x1 - center.dx) * factor,
            y1: center.dy + (s.y1 - center.dy) * factor,
            x2: center.dx + (s.x2 - center.dx) * factor,
            y2: center.dy + (s.y2 - center.dy) * factor,
          );
        }).toList(),
        images: page.images.map((img) {
          if (!_selImages.contains(img.id)) return img;
          final nx = center.dx + (img.x - center.dx) * factor;
          final ny = center.dy + (img.y - center.dy) * factor;
          return img.copyWith(
            x: nx,
            y: ny,
            width: (img.width * factor).clamp(48.0, page.width),
            height: (img.height * factor).clamp(48.0, page.height),
          );
        }).toList(),
      ),
    );
  }

  void _recolorLassoSelection(int colorValue) {
    if (!_hasLassoSelection || _lassoPageIndex >= _notebook.pages.length) {
      return;
    }
    final page = _notebook.pages[_lassoPageIndex];
    _updateSinglePage(
      _lassoPageIndex,
      page.copyWith(
        strokes: page.strokes
            .map(
              (s) => _selStrokes.contains(s.id)
                  ? s.copyWith(colorValue: colorValue)
                  : s,
            )
            .toList(),
        shapes: page.shapes
            .map(
              (s) => _selShapes.contains(s.id)
                  ? s.copyWith(strokeColorValue: colorValue)
                  : s,
            )
            .toList(),
        textBoxes: page.textBoxes
            .map(
              (t) => _selTexts.contains(t.id)
                  ? t.copyWith(colorValue: colorValue)
                  : t,
            )
            .toList(),
        tapes: page.tapes
            .map(
              (tp) => _selTapes.contains(tp.id)
                  ? tp.copyWith(colorValue: colorValue)
                  : tp,
            )
            .toList(),
      ),
    );
  }

  void _copyLassoSelection({bool duplicateImmediately = false}) {
    if (!_hasLassoSelection || _lassoPageIndex >= _notebook.pages.length) {
      return;
    }
    final page = _notebook.pages[_lassoPageIndex];
    final bundle = PageFragment(
      conversions: page.conversions
          .where((c) => _selStrokes.containsAll(c.ids))
          .toList(),
      strokes: page.strokes.where((s) => _selStrokes.contains(s.id)).toList(),
      shapes: page.shapes.where((s) => _selShapes.contains(s.id)).toList(),
      textBoxes: page.textBoxes.where((t) => _selTexts.contains(t.id)).toList(),
      stickyNotes: page.stickyNotes
          .where((s) => _selStickies.contains(s.id))
          .toList(),
      images: page.images.where((i) => _selImages.contains(i.id)).toList(),
      tapes: page.tapes.where((t) => _selTapes.contains(t.id)).toList(),
    );
    _clipboard = bundle;
    if (duplicateImmediately) {
      _pasteClipboard(offset: 28.0, targetPageIndex: _lassoPageIndex);
    } else {
      _showBanner('Selection copied');
    }
  }

  void _pasteClipboard({double offset = 24.0, int? targetPageIndex}) {
    final clip = _clipboard;
    if (clip == null || clip.isEmpty || _notebook.pages.isEmpty) {
      return;
    }
    final pageIdx = (targetPageIndex ?? _currentPageIndex)
        .clamp(0, _notebook.pages.length - 1);
    final page = _notebook.pages[pageIdx];
    if (page.deferred) return;

    final pasted = clip.copy(_uuid.v4, offset: offset);
    _updateSinglePage(pageIdx, pasted.appendTo(page));
    setState(() {
      _lassoPageIndex = pageIdx;
      _selStrokes = pasted.strokes.map((e) => e.id).toSet();
      _selShapes = pasted.shapes.map((e) => e.id).toSet();
      _selTexts = pasted.textBoxes.map((e) => e.id).toSet();
      _selStickies = pasted.stickyNotes.map((e) => e.id).toSet();
      _selImages = pasted.images.map((e) => e.id).toSet();
      _selTapes = pasted.tapes.map((e) => e.id).toSet();
      _lassoDelta = Offset.zero;
    });
  }

  // -------------------- Actions: Images, OCR, AI, Export --------------------

  Future<void> _insertImage() async {
    final source = await showDialog<ImageSource>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Insert Image'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, ImageSource.gallery),
            child: const ListTile(
              leading: Icon(Icons.photo_library_outlined),
              title: Text('Choose from Gallery / Files'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, ImageSource.camera),
            child: const ListTile(
              leading: Icon(Icons.camera_alt_outlined),
              title: Text('Take Photo'),
            ),
          ),
        ],
      ),
    );
    if (source == null) return;

    try {
      Uint8List? bytes;
      final picker = ImagePicker();
      try {
        final XFile? picked = await picker.pickImage(source: source);
        if (picked != null) {
          bytes = await picked.readAsBytes();
        }
      } catch (_) {
        if (source == ImageSource.gallery) {
          final filePick = await FilePicker.pickFile(
            dialogTitle: 'Select Image',
            type: FileType.image,
          );
          if (filePick != null && filePick.path != null) {
            bytes = await File(filePick.path!).readAsBytes();
          }
        } else {
          rethrow;
        }
      }
      if (bytes == null) return;

      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame().whenComplete(codec.dispose);
      final rawW = frame.image.width.toDouble();
      final rawH = frame.image.height.toDouble();
      frame.image.dispose();

      final fileName = 'img_${_uuid.v4().substring(0, 8)}.png';
      final destFile = await widget.storage.getAssetFile(
        _notebook.id,
        fileName,
      );
      await destFile.writeAsBytes(bytes, flush: true);

      if (!mounted) {
        if (await destFile.exists()) await destFile.delete();
        return;
      }
      final pageIdx = _currentPageIndex.clamp(0, _notebook.pages.length - 1);
      final page = _notebook.pages[pageIdx];
      if (page.deferred) {
        if (await destFile.exists()) await destFile.delete();
        if (mounted) _showBanner("Please wait for the page to load.");
        return;
      }
      final targetW = math.min(page.width * 0.65, 360.0);
      final targetH = targetW * (rawH / math.max(1.0, rawW));

      final imgEl = ImageElement(
        id: _uuid.v4(),
        x: (page.width - targetW) * 0.5,
        y: 120,
        width: targetW,
        height: targetH.clamp(60.0, page.height * 0.7),
        imageFileName: fileName,
      );

      _updateSinglePage(
        pageIdx,
        page.copyWith(images: [...page.images, imgEl]),
      );
      if (mounted) {
        setState(() {
          _selectedPageId = page.id;
          _selectedElementId = imgEl.id;
          _activeTool = PenToolType.pan;
        });
        _showBanner('Image inserted — drag to move, tap trash icon to delete');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not insert image: $e')));
      }
    }
  }

  // A timer cancellation alone cannot stop queued or in-flight recognition.
  // A generation also detects switching away and back to the same settings.
  void _invalidateLiveTransforms() {
    _liveGeneration++;
    _clearLivePendingQueue();
  }

  void _clearLivePendingQueue() {
    _liveTransformTimer?.cancel();
    _livePendingStrokeIds.clear();
    _livePendingPageId = null;
  }

  void _queueLiveHandwritingStroke(int pageIdx, InkStroke stroke) {
    _livePendingPageId = _notebook.pages[pageIdx].id;
    _livePendingStrokeIds.add(stroke.id);
    _scheduleLiveTransform();
  }

  void _scheduleLiveTransform() {
    _liveTransformTimer?.cancel();
    _liveTransformTimer = Timer(
      const Duration(seconds: 2),
      _flushLiveHandwritingTransform,
    );
  }

  Future<void> _chooseLiveHandwritingFormat() async {
    // Keep pending ink intact while choosing. Resume if the dialog is cancelled.
    _liveTransformTimer?.cancel();
    final pageIdx = _currentPageIndex.clamp(0, _notebook.pages.length - 1);
    final chosen = await showLiveHandwritingFormatDialog(
      context,
      currentStyle: _liveHandwritingStyle,
      onResetCase: widget.ocrService.resetCaseProfile,
      protection: _settings.smartInkProtection,
      onProtectionChanged: (value) {
        if (!mounted) return;
        setState(() {
          _invalidateLiveTransforms();
          _inkReviews.clear();
          _settings = _settings.copyWith(smartInkProtection: value);
        });
        widget.onSettingsChanged(_settings);
      },
      previewColorValue: _activeColor,
      paperColor: _notebook.pages[pageIdx].paperColor,
    );
    if (!mounted) return;
    if (chosen == _liveHandwritingStyle) {
      if (_livePendingStrokeIds.isNotEmpty) _scheduleLiveTransform();
      if (chosen != null) unawaited(_prepareLiveModel(chosen));
      return;
    }

    setState(() {
      _invalidateLiveTransforms();
      _inkReviews.clear();
      _liveHandwritingStyle = chosen;
      if (chosen != null &&
          (!_activeTool.isInkTool ||
              _activeTool == PenToolType.highlighter ||
              _activeTool == PenToolType.laser)) {
        _activePresetIndex = null;
        _activeTool = chosen.penTool;
      }
    });

    if (chosen != null) {
      _showBanner(
        'Live transform: ${chosen.label} — write naturally to transform',
      );
      unawaited(_prepareLiveModel(chosen));
    } else {
      _showBanner('Live handwriting transform turned off');
    }
  }

  Future<void> _prepareLiveModel(HandwritingFormatStyle style) async {
    final both = style.languageCode == 'auto' || _settings.smartInkProtection;
    if (both) _showBanner('Preparing English and Burmese…');
    final ready = await widget.ocrService.ensureDigitalInkModelReady(
      languageCode: both ? 'auto' : style.languageCode,
    );
    if (!mounted || style != _liveHandwritingStyle) return;
    if (!ready) {
      _showBanner(
        both
            ? 'Both models required. Connect to download. Original ink kept.'
            : 'Handwriting model unavailable. Connect to download.',
      );
    } else if (both || style.languageCode == 'my') {
      _showBanner('${style.label} ready. Pause for 2 seconds to convert.');
    }
  }

  Future<void> _flushLiveHandwritingTransform() {
    final style = _liveHandwritingStyle;
    if (style == null || _livePendingStrokeIds.isEmpty) return _liveTransforms;

    // Freeze only the batch whose pause elapsed. New strokes get their own timer.
    final pageId = _livePendingPageId!;
    final batchIds = Set<String>.of(_livePendingStrokeIds);
    _clearLivePendingQueue();
    final protection = _settings.smartInkProtection;
    final generation = _liveGeneration;
    _liveTransforms = _liveTransforms.then(
      (_) =>
          _transformLiveBatch(pageId, batchIds, style, protection, generation),
    );
    return _liveTransforms;
  }

  Future<void> _transformLiveBatch(
    String pageId,
    Set<String> batchIds,
    HandwritingFormatStyle style,
    bool protection,
    int generation,
  ) async {
    bool isCurrent() =>
        mounted &&
        generation == _liveGeneration &&
        style == _liveHandwritingStyle &&
        protection == _settings.smartInkProtection;
    if (!isCurrent()) return;
    final pageSnapshot = _notebook.pages.where((p) => p.id == pageId).firstOrNull;
    if (pageSnapshot == null) return;
    final targetStrokes = HandwritingRecognizer.filterInkStrokes(
      pageSnapshot.strokes.where((s) => batchIds.contains(s.id)).toList(),
    );
    if (targetStrokes.isEmpty) return;

    try {
      final burmese = style == HandwritingFormatStyle.burmese;
      final auto = style == HandwritingFormatStyle.automatic;
      String? status;
      final results = await widget.ocrService.recognizeHandwritingLines(
        strokes: targetStrokes,
        protection: protection,
        languageCode: style.languageCode,
        onStatus: (message) => status = message,
      );
      if (!isCurrent()) return;
      // Page order can change during the pause or the recognition call.
      final pageIdx = _notebook.pages.indexWhere((p) => p.id == pageId);
      if (pageIdx < 0) return;
      final livePage = _notebook.pages[pageIdx];
      final liveBatch = livePage.strokes
          .where((s) => batchIds.contains(s.id))
          .toList();
      final survivingById = {for (final s in liveBatch) s.id: s};
      // Allow partial batch survival if the user erased or edited one stroke
      // while OCR was running, without ever replacing a modified stroke.
      bool allIntact(RecognizedHandwritingLine line) =>
          line.strokes.isNotEmpty &&
          line.strokes.every((s) => survivingById[s.id] == s);
      final intactResults = results.where(allIntact).toList();
      if (results.isNotEmpty && intactResults.isEmpty) return;

      final pending = intactResults
          .where((line) => line.options.isNotEmpty)
          .toList();
      if (pending.isNotEmpty) {
        setState(() {
          _inkReviews.addAll(pending);
          if (_inkReviews.length > 100) {
            _inkReviews.removeRange(0, _inkReviews.length - 100);
          }
        });
      }
      final recognizedLines = intactResults
          .where(
            (line) =>
                line.options.isEmpty &&
                line.text.trim().isNotEmpty &&
                (!protection || !SmartInk.hasMath(line.text)) &&
                (burmese
                    ? RegExp(
                        r'^[က-႟ꩠ-ꩿꧠ-꧿0-9\s,.!?:;\x27"()\-\u2018\u2019\u201C\u201D]+$',
                      ).hasMatch(line.text)
                    : auto ||
                          HandwritingBeautifier.canRender(
                            line.text.trim(),
                            style,
                          )),
          )
          .toList();
      if (recognizedLines.isEmpty && pending.isNotEmpty) {
        _showBanner('Tap Review to choose a reading. Original ink kept.');
        return;
      }

      // Only replace accepted words. Other strokes in the same batch survive.
      final covered = recognizedLines
          .expand((line) => line.strokes)
          .map((stroke) => stroke.id)
          .toSet();
      if (covered.isEmpty || !batchIds.containsAll(covered)) {
        final hasUnsupportedSymbol =
            !burmese &&
            !auto &&
            intactResults.any(
              (line) =>
                  line.options.isEmpty &&
                  line.text.trim().isNotEmpty &&
                  (!protection || !SmartInk.hasMath(line.text)) &&
                  !HandwritingBeautifier.canRender(line.text.trim(), style),
            );
        _showBanner(
          status ??
              (hasUnsupportedSymbol
                  ? 'Unsupported symbol. Original ink kept.'
                  : protection
                  ? 'Smart Ink Protection: Original ink kept.'
                  : 'Could not format handwriting. Original ink kept.'),
        );
        return;
      }
      if (protection && covered.length < liveBatch.length) {
        _showBanner('Smart Ink Protection left uncertain strokes unchanged.');
      }
      final dominantColor = HandwritingBeautifier.dominantInkColor(
        liveBatch,
        _activeColor,
      );
      if (burmese || auto) {
        final unaccepted = liveBatch
            .where((s) => !covered.contains(s.id))
            .toList();
        final mergedLines = OcrService.mergeLineSegments(
          recognizedLines,
          unacceptedStrokes: unaccepted,
          spaceScriptTransitions: auto,
        );
        final boxes = <TextElement>[];
        covered.clear();
        for (final line in mergedLines) {
          final box = _liveTextBox(
            livePage,
            line,
            dominantColor,
            limitWidth: auto || protection,
            placed: boxes,
          );

          boxes.add(box);
          covered.addAll(line.strokes.map((s) => s.id));
        }
        _updateSinglePage(
          pageIdx,
          livePage.copyWith(
            strokes: livePage.strokes
                .where((s) => !covered.contains(s.id))
                .toList(),
            height: boxes.fold<double>(
              livePage.height,
              (h, b) => math.max(h, b.rect.bottom),
            ),
            textBoxes: [...livePage.textBoxes, ...boxes],
          ),
        );
        return;
      }
      _applyEnglishInk(pageIdx, livePage, recognizedLines, style);
    } catch (_) {
      if (isCurrent()) {
        _showBanner('Recognition unavailable. Original ink kept.');
      }
    }
  }

  void _applyEnglishInk(
    int pageIdx,
    NotePage livePage,
    List<RecognizedHandwritingLine> recognizedLines,
    HandwritingFormatStyle style, {
    NotePage? previousPage,
    InkConversion? replacing,
  }) {
    final liveBatch = recognizedLines.expand((line) => line.strokes).toList();
    if (liveBatch.isEmpty) return;
    final dominantColor = HandwritingBeautifier.dominantInkColor(
      liveBatch,
      _activeColor,
    );
    final covered = liveBatch.map((s) => s.id).toSet();
    final recognizedText = recognizedLines
        .map((e) => e.text.trim())
        .where((t) => t.isNotEmpty)
        .join(' ')
        .trim();
    if (recognizedText.isEmpty) return;

    final presentIds = covered;
    final lineHeights = [
      for (final line in recognizedLines)
        line.bounds.height.clamp(24.0, 64.0).toDouble(),
    ]..sort();
    // Use a cohesive median line height across multi-line batches when lines
    // are similar in size, while preserving intentional large headings.
    final medianBatchHeight = lineHeights.length >= 2
        ? lineHeights[lineHeights.length ~/ 2]
        : null;

    final transformed = <InkStroke>[];
    final conversions = [...livePage.conversions];
    RecognizedHandwritingLine? prevLine;
    double? prevStyledRight;
    for (final line in recognizedLines) {
      final lineWidth = line.strokes.isEmpty
          ? 3.0
          : line.strokes.fold<double>(0.0, (acc, s) => acc + s.width) /
                line.strokes.length;
      final useBatchHeight =
          medianBatchHeight != null &&
          line.bounds.height <= medianBatchHeight * 1.45 &&
          line.bounds.height >= medianBatchHeight * 0.55;
      final flowHeight =
          (useBatchHeight ? medianBatchHeight : line.bounds.height)
              .clamp(28.0, 64.0)
              .toDouble();
      double? startXOverride;
      if (prevLine != null && prevStyledRight != null) {
        final overlapY =
            math.min(prevLine.bounds.bottom, line.bounds.bottom) -
            math.max(prevLine.bounds.top, line.bounds.top);
        final minH = math.max(
          1.0,
          math.min(prevLine.bounds.height, line.bounds.height),
        );
        final refH = math.max(prevLine.bounds.height, line.bounds.height);
        final cyDist = (prevLine.bounds.center.dy - line.bounds.center.dy)
            .abs();
        final sameRow =
            overlapY > minH * 0.15 || cyDist <= math.max(18.0, refH * 0.7);
        final gap = line.bounds.left - prevLine.bounds.right;
        if (sameRow &&
            line.bounds.left >= prevLine.bounds.left &&
            gap <= refH * 2.2) {
          startXOverride = prevStyledRight + flowHeight * 0.36;
        }
      }
      final styled = HandwritingBeautifier.synthesizeText(
        text: line.text.trim(),
        targetBounds: line.bounds,
        style: style,
        colorValue: HandwritingBeautifier.dominantInkColor(
          line.strokes,
          dominantColor,
        ),
        baseWidth: lineWidth,
        maxPageWidth: livePage.width,
        nextId: _uuid.v4,
        lineHeightOverride: useBatchHeight ? medianBatchHeight : null,
        startXOverride: startXOverride,
      );
      if (styled.isEmpty) return;
      double maxX = styled.first.bounds.right;
      for (final s in styled.skip(1)) {
        final r = s.bounds.right;
        if (r > maxX) maxX = r;
      }
      prevLine = line;
      prevStyledRight = maxX;
      conversions.add(
        InkConversion(
          line.text.trim(),
          styled.map((s) => s.id).toSet(),
          line.strokes,
          styled.first.points.first,
          caseStyle: style == HandwritingFormatStyle.architecturalCaps
              ? null : style.name,
        ),
      );
      transformed.addAll(styled);
    }

    final firstIdx = livePage.strokes.indexWhere(
      (s) => presentIds.contains(s.id),
    );
    final updatedStrokes = <InkStroke>[];
    bool inserted = false;
    for (int i = 0; i < livePage.strokes.length; i++) {
      final s = livePage.strokes[i];
      if (presentIds.contains(s.id)) {
        if (!inserted && i == firstIdx) {
          updatedStrokes.addAll(transformed);
          inserted = true;
        }
        continue;
      }
      updatedStrokes.add(s);
    }
    if (!inserted) {
      updatedStrokes.addAll(transformed);
    }

    final prevOcr = livePage.ocrText.trim();
    if (replacing != null && previousPage != null) {
      final index = previousPage.conversions.indexOf(replacing);
      if (index < 0 || conversions.length != previousPage.conversions.length) return;
      conversions.insert(index, conversions.removeLast());
    }
    final nextOcr = replacing != null && previousPage != null
        ? previousPage.editConversionText({replacing: recognizedText})
        : prevOcr.isEmpty
        ? recognizedText
        : '$prevOcr $recognizedText'.trim();

    final nextHeight = transformed.fold<double>(
      livePage.height,
      (h, s) => math.max(h, s.bounds.bottom),
    );

    _updateSinglePage(
      pageIdx,
      livePage.copyWith(
        strokes: updatedStrokes,
        height: nextHeight,
        conversions: conversions,
        ocrText: nextOcr,
      ),
    );
  }

  // Store real text so shaping, search, editing, export and undo use the
  // same page elements as typed notes. Never substitute Latin ink glyphs.
  TextElement _liveTextBox(
    NotePage page,
    RecognizedHandwritingLine line,
    int color, {
    required bool limitWidth,
    List<TextElement> placed = const [],
  }) {
    final bounds = line.bounds;
    final initial = TextElement(
      id: _uuid.v4(),
      x: bounds.left - 6,
      y: bounds.top,
      text: line.text.trim(),
      fontSize: (bounds.height * .65).clamp(14.0, 42.0),
      colorValue: HandwritingBeautifier.dominantInkColor(line.strokes, color),
    );
    final fitted = TextPlacement.fit(
      initial,
      page,
      MediaQuery.textScalerOf(context),
      placed: placed,
      inkBounds: bounds,
      limitWidth: limitWidth,
    );
    return fitted.copyWith(
      originalInk: [
        for (final stroke in line.strokes)
          stroke.translate(-fitted.x, -fitted.y),
      ],
    );
  }

  Future<void> _openAiStudyHelper() async {
    if (_notebook.pages.isEmpty) return;
    final pageIdx = _currentPageIndex.clamp(0, _notebook.pages.length - 1);
    final page = _notebook.pages[pageIdx];
    if (page.deferred) return;
    final contextText = page
        .copyWith(clearBookmark: true)
        .searchableText
        .trim();
    final issue = contextText.isEmpty
        ? 'Add typed text, a sticky note or recognized handwriting first. '
              'The helper cannot read images or PDF backgrounds.'
        : AiStudyService.setupIssue(_settings);
    final promptCtrl = TextEditingController(
      text: 'Summarize the key concepts and quiz me with 3 practice questions.',
    );
    String? answer;
    String? errorMsg;
    bool loading = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.auto_awesome_rounded),
              SizedBox(width: 8),
              Expanded(child: Text('Study AI Helper')),
            ],
          ),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    issue ??
                        'Ask sends your question and ${contextText.length} characters '
                            'of page text to your provider. Check AI answers against your notes.',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: promptCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Ask about this page',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (loading) const LinearProgressIndicator(),
                  if (errorMsg != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        errorMsg!,
                        style: const TextStyle(color: Colors.red, fontSize: 13),
                      ),
                    ),
                  if (answer != null)
                    Container(
                      margin: const EdgeInsets.only(top: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Theme.of(ctx).colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: SelectableText(answer!),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
            FilledButton.icon(
              onPressed: loading || issue != null
                  ? null
                  : () async {
                      setS(() {
                        loading = true;
                        answer = null;
                        errorMsg = null;
                      });
                      try {
                        final res = await AiStudyService.askStudyHelper(
                          settings: _settings,
                          pageContextText: contextText,
                          prompt: promptCtrl.text.trim(),
                        );
                        if (!ctx.mounted) return;
                        setS(() {
                          answer = res;
                          loading = false;
                        });
                      } catch (e) {
                        if (!ctx.mounted) return;
                        setS(() {
                          errorMsg = AiStudyService.describeError(e);
                          loading = false;
                        });
                      }
                    },
              icon: const Icon(Icons.send_rounded, size: 18),
              label: const Text('Ask'),
            ),
          ],
        ),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => promptCtrl.dispose());
  }

  Future<void> _exportNotebookPdf({required bool share}) async {
    if (!await _flushSave() || !mounted) return;
    _showBanner('Generating PDF...');
    try {
      final bytes = await widget.pdfService.exportNotebookToPdfBytes(_notebook);
      final sanitized = _notebook.title
          .replaceAll(RegExp(r'[^\w\s-]+'), '_')
          .trim();
      final baseName = sanitized.isEmpty ? 'notebook' : sanitized;
      final safeName = '$baseName.pdf';
      if (share) {
        await Printing.sharePdf(bytes: bytes, filename: safeName);
      } else {
        final uri = await FilePicker.saveFile(
          fileName: safeName,
          bytes: bytes,
          mimeType: 'application/pdf',
          dialogTitle: 'Save Notebook as PDF',
        );
        if (uri != null && mounted) {
          _showBanner('Saved PDF!');
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('PDF export failed: $e')));
      }
    }
  }

  Future<void> _exportCurrentPagePng() async {
    if (_notebook.pages.isEmpty) return;
    final pageIdx = _currentPageIndex.clamp(0, _notebook.pages.length - 1);
    final page = _notebook.pages[pageIdx];
    if (page.deferred) return;
    _showBanner('Rendering PNG...');
    try {
      final pngBytes = await PageExportRenderer.renderPageToPngBytes(
        page,
        resolveAssetFile: (name) =>
            widget.storage.getAssetFile(_notebook.id, name),
        pixelRatio: 2.0,
      );
      final tempDir = await getTemporaryDirectory();
      final sanitized = _notebook.title
          .replaceAll(RegExp(r'[^\w\s-]+'), '_')
          .trim();
      final safeTitle = sanitized.isEmpty ? 'notebook' : sanitized;
      final tempFile = File(
        '${tempDir.path}${Platform.pathSeparator}${safeTitle}_p${pageIdx + 1}.png',
      );
      await tempFile.writeAsBytes(pngBytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(tempFile.path)],
          text: '${_notebook.title} - Page ${pageIdx + 1}',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('PNG export failed: $e')));
      }
    }
  }

  void _addPageAt(int insertIndex) {
    final template = _notebook.defaultTemplate;
    final color = _notebook.defaultPaperColor;
    final newPage = NotePage(
      id: _uuid.v4(),
      width: _notebook.pageWidth,
      height: _notebook.pageHeight,
      template: template,
      paperColor: color,
    );
    final pages = List<NotePage>.from(_notebook.pages);
    pages.insert(insertIndex.clamp(0, pages.length), newPage);
    _updatePages(pages);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fitPageToWidth(insertIndex.clamp(0, pages.length - 1));
    });
  }

  void _clearCurrentPage() async {
    if (_notebook.pages.isEmpty) return;
    final pageIdx = _currentPageIndex.clamp(0, _notebook.pages.length - 1);
    if (_notebook.pages[pageIdx].deferred) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Clear Page ${pageIdx + 1}?'),
        content: const Text(
          'Remove ink, shapes, images, text boxes, sticky notes, tape and recognized text? The page background stays. You can undo this.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok == true && mounted && pageIdx >= 0 && pageIdx < _notebook.pages.length) {
      _invalidateLiveTransforms();
      final p = _notebook.pages[pageIdx];
      _updateSinglePage(
        pageIdx,
        p.copyWith(
          strokes: const [],
          shapes: const [],
          textBoxes: const [],
          stickyNotes: const [],
          images: const [],
          tapes: const [],
          ocrText: '',
        ),
      );
    }
  }

  Future<void> _renameNotebook() async {
    var name = _notebook.title;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final suggestion = notebookSuggestion(
            widget.allNotebooks,
            name,
            _notebook.folderId,
            existing: _notebook,
          );
          return AlertDialog(
            scrollable: true,
            title: const Text('Rename Notebook'),
            content: LibraryNameField(
              initialValue: name,
              onChanged: (v) => setDialogState(() => name = v),
              suggestion: suggestion,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: name.trim().isNotEmpty && suggestion == null
                    ? () => Navigator.pop(ctx, true)
                    : null,
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && ok == true && name.trim().isNotEmpty) {
      setState(() {
        _notebook = _notebook.copyWith(
          title: name.trim(),
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
      });
      _scheduleSave();
    }
  }

  Future<void> _toggleSplitScreen() async {
    if (_splitNotebook != null) {
      setState(() => _splitNotebook = null);
      return;
    }
    final others = widget.allNotebooks
        .where((n) => !n.isTrashed && n.id != _notebook.id)
        .toList();
    if (others.isEmpty) {
      _showBanner('Create or import another notebook/PDF for Split View');
      return;
    }
    final picked = await showDialog<Notebook>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Open Second Note / PDF in Split View'),
        children: others.map((nb) {
          return SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, nb),
            child: ListTile(
              leading: Icon(
                nb.isPdfNotebook
                    ? Icons.picture_as_pdf_rounded
                    : Icons.menu_book_rounded,
              ),
              title: Text(nb.title),
              subtitle: Text('${nb.pageCount} pages'),
            ),
          );
        }).toList(),
      ),
    );
    if (picked != null && mounted) {
      try {
        final loaded = await widget.storage.loadNotebook(picked.id);
        if (loaded != null && mounted) {
          setState(() => _splitNotebook = loaded);
        }
      } catch (_) {
        if (mounted) {
          _showBanner('Could not open the selected reference notebook.');
        }
      }
    }
  }

  void _openPageManager() async {
    if (!await _hydrate(_notebook.pages) || !mounted) return;
    showDialog<void>(
      context: context,
      builder: (_) => PageManagerSheet(
        pages: _notebook.pages,
        currentPageIndex: _currentPageIndex,
        pagesListenable: _pagesNotifier,
        currentPageIndexListenable: _pageIndexNotifier,
        onSelectPage: (idx) => _fitPageToWidth(idx),
        onAddPage: _addPageAt,
        onDuplicatePage: (idx) {
          final src = _notebook.pages[idx];
          final copy = PageFragment.duplicatePage(src, _uuid.v4);
          final list = List<NotePage>.from(_notebook.pages);
          list.insert(idx + 1, copy);
          _updatePages(list);
        },
        onDeletePage: (idx) {
          if (_notebook.pages.length <= 1) return;
          _clearLassoSelection();
          final list = List<NotePage>.from(_notebook.pages)..removeAt(idx);
          _updatePages(list);
          setState(() => _selectedElementId = null);
        },
        onMovePage: (from, to) {
          _clearLassoSelection();
          final list = List<NotePage>.from(_notebook.pages);
          final item = list.removeAt(from);
          list.insert(to, item);
          _updatePages(list);
          setState(() => _selectedElementId = null);
        },
        onUpdatePageStyle: (idx, template, color) {
          final p = _notebook.pages[idx];
          _updateSinglePage(
            idx,
            p.copyWith(template: template, paperColor: color),
          );
        },
        onUpdateBookmark: (idx, title) {
          final p = _notebook.pages[idx];
          _updateSinglePage(
            idx,
            p.copyWith(bookmarkTitle: title, clearBookmark: title == null),
          );
        },
      ),
    );
  }

  void _openFlashcards() {
    showDialog<void>(
      context: context,
      builder: (_) => FlashcardsSheet(
        flashcards: _notebook.flashcards,
        currentPageIndex: _currentPageIndex,
        onSaveFlashcards: (updated) {
          setState(() {
            _notebook = _notebook.copyWith(
              flashcards: updated,
              updatedAtMs: DateTime.now().millisecondsSinceEpoch,
            );
          });
          _scheduleSave();
        },
        onJumpToPage: (idx) => _fitPageToWidth(idx),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _leaveEditor();
      },
      child: Scaffold(
        backgroundColor: theme.colorScheme.surfaceContainerHighest,
        body: SafeArea(
          child: Column(
            children: [
              _buildTopBar(theme),
              EditorToolDock(
                activeTool: _activeTool,
                activeColor: _activeColor,
                activeWidth: _activeWidth,
                activeOpacity: _activeOpacity,
                activeShapeKind: _activeShapeKind,
                presets: _settings.penPresets,
                activePresetIndex: _activePresetIndex,
                shapeHoldSnap: _settings.shapeHoldSnap,
                liveHandwritingStyle: _liveHandwritingStyle,
                onOpenLiveHandwritingFormat: _chooseLiveHandwritingFormat,
                recentColors: _settings.recentColors,
                onSelectTool: (t) {
                  if ((!t.isInkTool ||
                          t == PenToolType.highlighter ||
                          t == PenToolType.laser) &&
                      _livePendingStrokeIds.isNotEmpty) {
                    unawaited(_flushLiveHandwritingTransform());
                  }
                  setState(() {
                    final prevTool = _activeTool;
                    _activeTool = t;
                    _activePresetIndex = null;
                    if (t == PenToolType.highlighter) {
                      if (_activeWidth < 10) _activeWidth = 20.0;
                      _activeOpacity = 0.38;
                    } else if (t.isInkTool) {
                      if (prevTool == PenToolType.highlighter ||
                          _activeWidth > 16) {
                        if (_activeWidth > 16) _activeWidth = 3.0;
                        _activeOpacity = 1.0;
                      }
                    }
                  });
                },
                onSelectPreset: (idx) {
                  final slot = _settings.penPresets[idx];
                  setState(() {
                    _activePresetIndex = idx;
                    _activeTool = slot.tool;
                    _activeColor = slot.colorValue;
                    _activeWidth = slot.width;
                    _activeOpacity = slot.opacity;
                  });
                },
                onSelectColor: (c) {
                  setState(() {
                    _activeColor = c;
                    if (_activePresetIndex != null) {
                      final list = List<PenPresetSlot>.from(
                        _settings.penPresets,
                      );
                      list[_activePresetIndex!] = list[_activePresetIndex!]
                          .copyWith(colorValue: c);
                      _settings = _settings.copyWith(penPresets: list);
                    }
                    if (!EditorToolDock.quickColors.contains(c)) {
                      final recents = [
                        c,
                        ..._settings.recentColors.where((e) => e != c),
                      ].take(10).toList();
                      _settings = _settings.copyWith(recentColors: recents);
                    }
                    widget.onSettingsChanged(_settings);
                  });
                },
                onChangeWidth: (w) {
                  setState(() {
                    _activeWidth = w;
                    if (_activePresetIndex != null) {
                      final list = List<PenPresetSlot>.from(
                        _settings.penPresets,
                      );
                      list[_activePresetIndex!] = list[_activePresetIndex!]
                          .copyWith(width: w);
                      _settings = _settings.copyWith(penPresets: list);
                      widget.onSettingsChanged(_settings);
                    }
                  });
                },
                onChangeOpacity: (op) {
                  setState(() {
                    _activeOpacity = op;
                    if (_activePresetIndex != null) {
                      final list = List<PenPresetSlot>.from(
                        _settings.penPresets,
                      );
                      list[_activePresetIndex!] = list[_activePresetIndex!]
                          .copyWith(opacity: op);
                      _settings = _settings.copyWith(penPresets: list);
                      widget.onSettingsChanged(_settings);
                    }
                  });
                },
                onChangeShapeKind: (k) => setState(() => _activeShapeKind = k),
                onToggleShapeHoldSnap: () {
                  final next = _settings.copyWith(
                    shapeHoldSnap: !_settings.shapeHoldSnap,
                  );
                  setState(() => _settings = next);
                  widget.onSettingsChanged(next);
                },
                onInsertImage: _insertImage,
                onClearCurrentPage: _clearCurrentPage,
              ),
              if (_studyMode) _buildStudyModeBanner(theme),
              if (_liveHandwritingStyle != null)
                _buildLiveTransformBanner(theme),
              Expanded(
                child: Row(
                  children: [
                    Expanded(flex: 3, child: _buildMainViewport(theme)),
                    if (_splitNotebook != null)
                      Expanded(
                        flex: 2,
                        child: SplitReferencePane(
                          storage: widget.storage,
                          initialNotebook: _splitNotebook!,
                          availableNotebooks: widget.allNotebooks
                              .where((n) => !n.isTrashed)
                              .toList(),
                          onClose: () => setState(() => _splitNotebook = null),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(ThemeData theme) {
    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back to Library',
            onPressed: _leaveEditor,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 170),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _renameNotebook,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Text(
                  _notebook.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    padding: const EdgeInsets.all(6),
                    tooltip: 'Undo',
                    onPressed: _undoStack.isEmpty ? null : _undo,
                    icon: const Icon(Icons.undo_rounded, size: 20),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    padding: const EdgeInsets.all(6),
                    tooltip: 'Redo',
                    onPressed: _redoStack.isEmpty ? null : _redo,
                    icon: const Icon(Icons.redo_rounded, size: 20),
                  ),
                  if (_clipboard != null && !_clipboard!.isEmpty)
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      padding: const EdgeInsets.all(6),
                      tooltip: 'Paste copied items',
                      onPressed: () => _pasteClipboard(),
                      icon: const Icon(Icons.content_paste_rounded, size: 20),
                    ),
                  const SizedBox(width: 4),
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                    avatar: const Icon(Icons.layers_outlined, size: 15),
                    label: Text(
                      '${_currentPageIndex + 1} / ${_notebook.pages.length}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onPressed: _openPageManager,
                  ),
                  const SizedBox(width: 4),
                  Tooltip(
                    message: _settings.palmRejection
                        ? 'Palm Rejection ON (Stylus draws, Finger pans)'
                        : 'Palm Rejection OFF (Finger & Stylus draw)',
                    child: FilterChip(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                      avatar: Icon(
                        _settings.palmRejection
                            ? Icons.back_hand_outlined
                            : Icons.touch_app_outlined,
                        size: 15,
                      ),
                      label: const Text('Palm Reject'),
                      selected: _settings.palmRejection,
                      onSelected: (v) {
                        final next = _settings.copyWith(palmRejection: v);
                        setState(() => _settings = next);
                        widget.onSettingsChanged(next);
                      },
                    ),
                  ),
                  const SizedBox(width: 4),
                  Tooltip(
                    message: 'Study Mode (Tap Recall Tape to test yourself)',
                    child: FilterChip(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                      avatar: Icon(
                        _studyMode
                            ? Icons.visibility_rounded
                            : Icons.school_outlined,
                        size: 15,
                      ),
                      label: const Text('Study'),
                      selected: _studyMode,
                      onSelected: (v) => setState(() => _studyMode = v),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    padding: const EdgeInsets.all(6),
                    tooltip: 'Split-Screen Reference',
                    isSelected: _splitNotebook != null,
                    onPressed: _toggleSplitScreen,
                    icon: const Icon(Icons.vertical_split_rounded, size: 20),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    padding: const EdgeInsets.all(6),
                    tooltip: 'Lecture Audio Recorder',
                    isSelected: _showAudioBar,
                    onPressed: () async {
                      if (_showAudioBar &&
                          !await (_audioKey.currentState?.finishRecording() ??
                              Future.value(true))) {
                        return;
                      }
                      if (mounted) {
                        setState(() => _showAudioBar = !_showAudioBar);
                      }
                    },
                    icon: const Icon(Icons.mic_none_rounded, size: 20),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    padding: const EdgeInsets.all(6),
                    tooltip: 'Flashcards (${_notebook.flashcards.length})',
                    onPressed: _openFlashcards,
                    icon: Badge(
                      isLabelVisible: _notebook.flashcards.isNotEmpty,
                      label: Text('${_notebook.flashcards.length}'),
                      child: const Icon(Icons.style_outlined, size: 20),
                    ),
                  ),
                  PopupMenuButton<String>(
                    padding: const EdgeInsets.all(6),
                    tooltip: 'Page, Handwriting & Export Options',
                    onSelected: (action) async {
                      switch (action) {
                        case 'add_page':
                          _addPageAt(_currentPageIndex + 1);
                          break;
                        case 'restore_ink':
                          final idx = _currentPageIndex;
                          final page = _notebook.pages[idx];
                          if (page.conversions.isNotEmpty) {
                            _clearLassoSelection();
                            _updateSinglePage(
                              idx,
                              page.restoreConversion(page.conversions.last),
                            );
                          }
                          break;
                        case 'live_format':
                          await _chooseLiveHandwritingFormat();
                          break;
                        case 'ai':
                          await _openAiStudyHelper();
                          break;
                        case 'export_pdf_save':
                          await _exportNotebookPdf(share: false);
                          break;
                        case 'export_pdf_share':
                          await _exportNotebookPdf(share: true);
                          break;
                        case 'export_png':
                          await _exportCurrentPagePng();
                          break;
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'add_page',
                        child: ListTile(
                          leading: Icon(Icons.note_add_outlined),
                          title: Text('Insert New Page After Current'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                      PopupMenuItem(
                        value: 'live_format',
                        child: ListTile(
                          leading: Icon(
                            Icons.auto_fix_high_rounded,
                            color: _liveHandwritingStyle != null
                                ? theme.colorScheme.primary
                                : null,
                          ),
                          title: const Text('Live Handwriting Transform'),
                          subtitle: Text(
                            _liveHandwritingStyle == null
                                ? 'Off — choose format first'
                                : 'Active: ${_liveHandwritingStyle!.label}',
                          ),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                      if (_notebook
                          .pages[_currentPageIndex]
                          .conversions
                          .isNotEmpty)
                        const PopupMenuItem(
                          value: 'restore_ink',
                          child: ListTile(
                            leading: Icon(Icons.restore_rounded),
                            title: Text('Restore last English ink'),
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      const PopupMenuItem(
                        value: 'ai',
                        child: ListTile(
                          leading: Icon(Icons.auto_awesome_outlined),
                          title: Text('Study AI Helper (BYOK)'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                      const PopupMenuDivider(),
                      const PopupMenuItem(
                        value: 'export_pdf_save',
                        child: ListTile(
                          leading: Icon(Icons.save_alt_rounded),
                          title: Text('Save Notebook as PDF'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'export_pdf_share',
                        child: ListTile(
                          leading: Icon(Icons.picture_as_pdf_outlined),
                          title: Text('Share / Print PDF'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'export_png',
                        child: ListTile(
                          leading: Icon(Icons.image_outlined),
                          title: Text('Share Current Page as PNG'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStudyModeBanner(ThemeData theme) {
    return Container(
      width: double.infinity,
      color: theme.colorScheme.primaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          Icon(
            Icons.psychology_rounded,
            size: 18,
            color: theme.colorScheme.onPrimaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Active Recall Study Mode — tap any Recall Tape strip to peek or hide.',
              style: TextStyle(
                color: theme.colorScheme.onPrimaryContainer,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: () async {
              if (!await _hydrate(_notebook.pages) || !mounted) return;
              final updated = _notebook.pages.map((p) {
                return p.copyWith(
                  tapes: p.tapes
                      .map((t) => t.copyWith(revealed: false))
                      .toList(),
                );
              }).toList();
              _updatePages(updated, recordUndo: false);
            },
            child: const Text('Hide All'),
          ),
          TextButton(
            onPressed: () async {
              if (!await _hydrate(_notebook.pages) || !mounted) return;
              final updated = _notebook.pages.map((p) {
                return p.copyWith(
                  tapes: p.tapes
                      .map((t) => t.copyWith(revealed: true))
                      .toList(),
                );
              }).toList();
              _updatePages(updated, recordUndo: false);
            },
            child: const Text('Reveal All'),
          ),
        ],
      ),
    );
  }

  Future<void> _correctCase(int index, InkConversion entry) async {
    final style = HandwritingFormatStyle.values
        .where((s) => s.languageCode == 'en' && s.name == entry.caseStyle)
        .firstOrNull;
    if (style == null || entry.source.isEmpty) return;
    final original = _notebook.pages[index];
    final corrected = await showCapitalizationDialog(context, entry.text);
    if (!mounted || corrected == null || corrected == entry.text ||
        index >= _notebook.pages.length || !identical(original, _notebook.pages[index]) ||
        !original.conversions.contains(entry)) {
      return;
    }
    final restored = original.restoreConversion(entry);
    final ids = entry.source.map((s) => s.id).toSet();
    final ink = restored.strokes.where((s) => ids.contains(s.id)).toList();
    if (ink.length != entry.source.length) return;
    _applyEnglishInk(index, restored, [
      RecognizedHandwritingLine(
        text: corrected, strokes: ink,
        bounds: HandwritingRecognizer.boundsOfStrokes(ink),
      ),
    ], style, previousPage: original, replacing: entry);
    if (identical(original, _notebook.pages[index])) return;
    setState(() => _selectedElementId = null);
    _learnEdit(ink, entry.text, corrected);
  }

  Future<void> _reviewInk(RecognizedHandwritingLine line) async {
    final index = _currentPageIndex;
    final pageId = _notebook.pages[index].id;
    final b = line.bounds;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Choose a reading'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 80,
              width: 240,
              child: FittedBox(
                child: CustomPaint(
                  size: Size(b.width + 12, b.height + 12),
                  painter: InkCanvasPainter(
                    shapes: const [],
                    strokes: [
                      for (final stroke in line.strokes)
                        stroke
                            .translate(6 - b.left, 6 - b.top)
                            .copyWith(
                              colorValue: Theme.of(
                                ctx,
                              ).colorScheme.onSurface.toARGB32(),
                            ),
                    ],
                  ),
                ),
              ),
            ),
            for (final text in line.options)
              ListTile(
                title: Text(
                  text,
                  style: TextStyle(
                    fontFamily:
                        RegExp(
                          r'[\u1000-\u109F\uAA60-\uAA7F\uA9E0-\uA9FF]',
                        ).hasMatch(text)
                        ? 'NotoMyanmar'
                        : null,
                    fontFamilyFallback: const ['NotoMyanmar'],
                  ),
                ),
                onTap: () => Navigator.pop(ctx, text),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('Keep ink'),
          ),
        ],
      ),
    );
    if (!mounted ||
        choice == null ||
        index >= _notebook.pages.length ||
        !_inkReviews.contains(line)) {
      return;
    }
    final page = _notebook.pages[index];
    if (page.id != pageId || !page.strokes.toSet().containsAll(line.strokes)) {
      return;
    }
    setState(() => _inkReviews.remove(line));
    if (choice.isEmpty) return;
    final selected = RecognizedHandwritingLine(
      text: _liveHandwritingStyle == HandwritingFormatStyle.automatic
          ? SmartInk.spaceScriptTransitions(choice)
          : choice,
      bounds: b,
      strokes: line.strokes,
    );
    final style = _liveHandwritingStyle;
    if (style == null) return;
    final alternative = line.options.where((candidate) =>
        candidate != choice && candidate.toLowerCase() == choice.toLowerCase()).firstOrNull;
    void learnChoice() {
      if (alternative != null && style != HandwritingFormatStyle.architecturalCaps &&
          !identical(page, _notebook.pages[index])) {
        _learnEdit(line.strokes, alternative, choice);
      }
    }
    if (style.languageCode == 'en') {
      if (HandwritingBeautifier.canRender(choice, style)) {
        _applyEnglishInk(index, page, [selected], style);
        learnChoice();
      }
      return;
    }
    final box = _liveTextBox(page, selected, _activeColor, limitWidth: true);
    _updateSinglePage(
      index,
      page.copyWith(
        strokes: page.strokes.where((s) => !line.strokes.contains(s)).toList(),
        height: math.max(page.height, box.rect.bottom),
        textBoxes: [...page.textBoxes, box],
      ),
    );
    learnChoice();
  }

  Widget _buildLiveTransformBanner(ThemeData theme) {
    final style = _liveHandwritingStyle!;
    final visibleInk = _inkReviews.isEmpty
        ? null
        : _notebook.pages[_currentPageIndex].strokes.toSet();
    final pending = _inkReviews
        .where((line) => visibleInk!.containsAll(line.strokes))
        .toList();
    return Container(
      width: double.infinity,
      color: theme.colorScheme.secondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      child: Row(
        children: [
          Icon(
            Icons.auto_fix_high_rounded,
            size: 17,
            color: theme.colorScheme.onSecondaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: pending.isNotEmpty
                ? TextButton(
                    onPressed: () => _reviewInk(pending.first),
                    child: Text('Review (${pending.length})'),
                  )
                : Text(
                    style == HandwritingFormatStyle.automatic
                        ? (_settings.smartInkProtection
                              ? 'Auto · English + Burmese · 2s · Smart Ink Protection'
                              : 'Auto · English + Burmese · 2s · Protection off')
                        : 'Live Transform: ${style.label} — pause for 2 seconds to convert.',
                    style: TextStyle(
                      color: theme.colorScheme.onSecondaryContainer,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
          TextButton(
            onPressed: _chooseLiveHandwritingFormat,
            child: const Text('Change'),
          ),
          TextButton(
            onPressed: () {
              setState(() {
                _inkReviews.clear();
                _liveHandwritingStyle = null;
                _invalidateLiveTransforms();
              });
            },
            child: const Text('Off'),
          ),
        ],
      ),
    );
  }

  Widget _buildMainViewport(ThemeData theme) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final resized = _viewportSize != constraints.biggest;
        _viewportSize = constraints.biggest;
        if (_viewportInitialized &&
            (resized ||
                _notebook.pages
                    .getRange(_firstVisible, _lastVisible + 1)
                    .any(
                      (p) =>
                          p.deferred &&
                          !_failedPages.contains(p.id) &&
                          !_inFlight.containsKey(p.id),
                    ))) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _preloadVisiblePdfPages();
          });
        }
        if (!_viewportInitialized) {
          _viewportInitialized = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _fitPageToWidth(_currentPageIndex);
          });
        }

        return Stack(
          children: [
            ClipRect(
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _handlePointerDown,
                onPointerMove: _handlePointerMove,
                onPointerUp: _handlePointerUp,
                onPointerCancel: _handlePointerCancel,
                onPointerSignal: _handlePointerSignal,
                child: SizedBox.expand(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: _pan.dx,
                        top: _pan.dy,
                        child: Transform.scale(
                          scale: _scale,
                          alignment: Alignment.topLeft,
                          child: SizedBox(
                            width: _worldWidth,
                            height: _worldHeight,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                for (
                                  int i = _firstVisible;
                                  i <= _lastVisible;
                                  i++
                                )
                                  _buildPageWidget(i, _notebook.pages[i]),
                                Positioned(
                                  left: (_worldWidth - 260) * 0.5,
                                  top: _worldHeight - 110,
                                  width: 260,
                                  height: 44,
                                  child: OutlinedButton.icon(
                                    onPressed: () =>
                                        _addPageAt(_notebook.pages.length),
                                    icon: const Icon(Icons.add_rounded),
                                    label: const Text('Add New Page'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Zoom badge & quick page jump
            Positioned(
              right: 16,
              bottom: 16,
              child: Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(24),
                color: theme.colorScheme.surface.withValues(alpha: 0.94),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Previous Page',
                        onPressed: _currentPageIndex > 0
                            ? () => _fitPageToWidth(_currentPageIndex - 1)
                            : null,
                        icon: const Icon(Icons.keyboard_arrow_up_rounded),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => _fitPageToWidth(_currentPageIndex),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text(
                            '${(_scale * 100).round()}%',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Next Page',
                        onPressed:
                            _currentPageIndex < _notebook.pages.length - 1
                            ? () => _fitPageToWidth(_currentPageIndex + 1)
                            : null,
                        icon: const Icon(Icons.keyboard_arrow_down_rounded),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Lasso Selection Floating Action Bar
            if (_hasLassoSelection)
              Positioned(
                bottom: 20,
                left: 0,
                right: 0,
                child: Center(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: _buildLassoActionBar(theme),
                  ),
                ),
              ),

            // Audio Lecture Bar Overlay
            if (_showAudioBar)
              Positioned(
                top: 12,
                right: 16,
                child: AudioRecorderBar(
                  key: _audioKey,
                  notebook: _notebook,
                  currentPageIndex: _currentPageIndex,
                  storage: widget.storage,
                  audioService: _audioService,
                  onRecordingAdded: (rec) {
                    setState(() {
                      _notebook = _notebook.copyWith(
                        recordings: [..._notebook.recordings, rec],
                        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
                      );
                    });
                    _scheduleSave();
                  },
                  onRecordingDeleted: (rec) {
                    _removedAssets.add(rec.fileName);
                    setState(() {
                      _notebook = _notebook.copyWith(
                        recordings: _notebook.recordings
                            .where((r) => r.id != rec.id)
                            .toList(),
                        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
                      );
                    });
                    _scheduleSave();
                  },
                  onJumpToPage: (idx) => _fitPageToWidth(idx),
                  onClose: () => setState(() => _showAudioBar = false),
                ),
              ),

            // Status toast banner
            if (_statusBanner != null)
              Positioned(
                top: 14,
                left: 0,
                right: 0,
                child: Center(
                  child: Material(
                    elevation: 4,
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(20),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      child: Text(
                        _statusBanner!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildPageWidget(int index, NotePage page) {
    if (page.deferred) {
      return Positioned.fromRect(
        rect: _pageRectInWorld(index),
        child: const ColoredBox(
          color: Colors.white,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    final left = _pageLeft(index);
    final top = _pageTop(index);
    final isDrawingHere =
        _drawingPointerId != null && _drawingPageIndex == index;
    final selRect = (_hasLassoSelection && _lassoPageIndex == index)
        ? _lassoSelectionBounds()
        : null;

    return Positioned(
      left: left,
      top: top,
      width: page.width,
      height: page.height,
      child: Container(
        decoration: BoxDecoration(
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.14),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // Page number tag above page
            Positioned(
              top: -22,
              left: 4,
              child: Row(
                children: [
                  Text(
                    'Page ${index + 1}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (page.isBookmarked) ...[
                    const SizedBox(width: 8),
                    const Icon(
                      Icons.bookmark_rounded,
                      size: 14,
                      color: Color(0xFFF59E0B),
                    ),
                    const SizedBox(width: 2),
                    Text(
                      page.bookmarkTitle!,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFFD97706),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // Background Paper / PDF Page
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: PaperPainter(
                    template: page.template,
                    paperColor: page.paperColor,
                    pdfBackgroundHeight: page.pdfBackgroundHeight,
                    pdfImage: page.pdfBackgroundFile != null
                        ? _pdfImageCache[page.pdfBackgroundFile!]
                        : null,
                  ),
                ),
              ),
            ),

            // Under-ink Rich Elements (Inserted Images & Sticky Notes so handwriting on top is visible)
            Positioned.fill(
              child: _buildElementsLayer(
                index: index,
                page: page,
                part: PageElementsLayerPart.underInk,
              ),
            ),

            // Ink + Shapes Layer (IgnorePointer so elements below stay clickable/draggable)
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: InkCanvasPainter(
                      strokes: page.strokes,
                      shapes: page.shapes,
                      activeStroke: isDrawingHere ? _activeStroke : null,
                      previewPoints: isDrawingHere ? _livePoints : null,
                      activeShape: isDrawingHere ? _activeShape : null,
                      laserPoints: _laserPageIndex == index
                          ? _laserPoints
                          : const [],
                      eraserCursor: _eraserPageIndex == index
                          ? _eraserCursor
                          : null,
                      eraserRadius: _settings.eraserRadius,
                      lassoPolygon:
                          (_activeTool == PenToolType.lasso &&
                              _lassoPageIndex == index)
                          ? _lassoPolygon
                          : const [],
                      selectedStrokeIds: _lassoPageIndex == index
                          ? _selStrokes
                          : const {},
                      selectedShapeIds: _lassoPageIndex == index
                          ? _selShapes
                          : const {},
                      selectionDelta: _lassoPageIndex == index
                          ? _lassoDelta
                          : Offset.zero,
                    ),
                  ),
                ),
              ),
            ),

            // Over-ink Rich Elements (Text Boxes, Recall Tape & Selected Element Controls)
            Positioned.fill(
              child: _buildElementsLayer(
                index: index,
                page: page,
                part: PageElementsLayerPart.overInk,
              ),
            ),

            // Dashed Lasso Bounding Box
            if (selRect != null)
              Positioned.fromRect(
                rect: selRect,
                child: IgnorePointer(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: const Color(0xFF4F46E5),
                        width: 2,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildElementsLayer({
    required int index,
    required NotePage page,
    required PageElementsLayerPart part,
  }) {
    return PageElementsLayer(
      notebookId: _notebook.id,
      page: page,
      storage: widget.storage,
      activeTool: _activeTool,
      studyMode: _studyMode,
      selectedElementId: _selectedPageId == page.id ? _selectedElementId : null,
      selectedLassoTapeIds: _lassoPageIndex == index ? _selTapes : const {},
      selectedLassoTextIds: _lassoPageIndex == index ? _selTexts : const {},
      selectedLassoStickyIds: _lassoPageIndex == index
          ? _selStickies
          : const {},
      selectedLassoImageIds: _lassoPageIndex == index ? _selImages : const {},
      lassoDelta: _lassoPageIndex == index ? _lassoDelta : Offset.zero,
      part: part,
      recentColors: _settings.recentColors,
      onElementInteractionChanged: (active) {
        _elementInteractionActive = active;
      },
      onSelectElement: (id) => setState(() {
        _selectedPageId = page.id;
        _selectedElementId = id;
      }),
      onEditBegin: _pushUndoSnapshot,
      onUpdateTextBox: (tb, {bool recordUndo = true}) {
        final cur = _notebook.pages[index];
        final previous = cur.textBoxes.where((e) => e.id == tb.id).firstOrNull;
        if (previous == null) return;
        final changed =
            previous.text != tb.text ||
            previous.fontSize != tb.fontSize ||
            previous.bold != tb.bold ||
            previous.italic != tb.italic;
        final fitted = changed
            ? TextPlacement.fit(tb, cur, MediaQuery.textScalerOf(context))
            : tb;
        _updateSinglePage(
          index,
          cur.copyWith(
            height: math.max(cur.height, fitted.rect.bottom),
            textBoxes: cur.textBoxes
                .map((e) => e.id == tb.id ? fitted : e)
                .toList(),
          ),
          recordUndo: recordUndo,
        );
        if (previous.originalInk.isNotEmpty && previous.text != tb.text &&
            previous.text.toLowerCase() == tb.text.toLowerCase()) {
          _learnEdit(previous.originalInk, previous.text, tb.text,
              learnShapes: previous.inkMatchesText);
        }
      },
      onMoveTextBox: (id, delta) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            textBoxes: cur.textBoxes.map((e) {
              if (e.id != id) return e;
              return e.copyWith(
                x: (e.x + delta.dx).clamp(-e.width + 32, cur.width - 32),
                y: (e.y + delta.dy).clamp(-e.height + 32, cur.height - 32),
              );
            }).toList(),
          ),
          recordUndo: false,
        );
      },
      onResizeTextBox: (id, delta) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            textBoxes: cur.textBoxes.map((e) {
              if (e.id != id) return e;
              return e.copyWith(
                width: (e.width + delta.dx).clamp(80.0, cur.width),
                height: (e.height + delta.dy).clamp(40.0, cur.height),
              );
            }).toList(),
          ),
          recordUndo: false,
        );
      },
      onRestoreInk: (box) {
        final cur = _notebook.pages[index];
        if (!cur.textBoxes.contains(box) || box.originalInk.isEmpty) return;
        _updateSinglePage(
          index,
          cur.copyWith(
            strokes: [...cur.strokes, ...box.restoreInk(() => _uuid.v4())],
            textBoxes: cur.textBoxes.where((e) => e.id != box.id).toList(),
          ),
        );
        setState(() => _selectedElementId = null);
      },
      onMoveConversion: (entry, delta) {
        final cur = _notebook.pages[index];
        final bounds = entry.boundsIn(cur.strokes, padding: 0);
        if (bounds == null) return;
        final dx = delta.dx.clamp(
          -bounds.right + 32,
          cur.width - 32 - bounds.left,
        );
        final dy = delta.dy.clamp(
          -bounds.bottom + 32,
          cur.height - 32 - bounds.top,
        );
        _updateSinglePage(
          index,
          cur.copyWith(
            strokes: [
              for (final s in cur.strokes)
                if (entry.ids.contains(s.id)) s.translate(dx, dy) else s,
            ],
          ),
          recordUndo: false,
        );
      },
      onCorrectCase: (entry) => _correctCase(index, entry),
      onRestoreConversion: (entry) {
        final cur = _notebook.pages[index];
        _clearLassoSelection();
        _updateSinglePage(index, cur.restoreConversion(entry));
        setState(() => _selectedElementId = null);
      },
      onDeleteConversion: (entry) {
        final cur = _notebook.pages[index];
        _clearLassoSelection();
        _updateSinglePage(
          index,
          cur.copyWith(
            strokes: cur.strokes
                .where((s) => !entry.ids.contains(s.id))
                .toList(),
          ),
        );
        setState(() => _selectedElementId = null);
      },
      onDeleteTextBox: (id) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            textBoxes: cur.textBoxes.where((e) => e.id != id).toList(),
          ),
        );
        setState(() => _selectedElementId = null);
      },
      onUpdateStickyNote: (sn, {bool recordUndo = true}) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            stickyNotes: cur.stickyNotes
                .map((e) => e.id == sn.id ? sn : e)
                .toList(),
          ),
          recordUndo: recordUndo,
        );
      },
      onMoveStickyNote: (id, delta) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            stickyNotes: cur.stickyNotes.map((e) {
              if (e.id != id) return e;
              return e.copyWith(
                x: (e.x + delta.dx).clamp(-e.width + 32, cur.width - 32),
                y: (e.y + delta.dy).clamp(-e.height + 32, cur.height - 32),
              );
            }).toList(),
          ),
          recordUndo: false,
        );
      },
      onResizeStickyNote: (id, delta) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            stickyNotes: cur.stickyNotes.map((e) {
              if (e.id != id) return e;
              return e.copyWith(
                width: (e.width + delta.dx).clamp(120.0, cur.width),
                height: (e.height + delta.dy).clamp(90.0, cur.height),
              );
            }).toList(),
          ),
          recordUndo: false,
        );
      },
      onDeleteStickyNote: (id) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            stickyNotes: cur.stickyNotes.where((e) => e.id != id).toList(),
          ),
        );
        setState(() => _selectedElementId = null);
      },
      onUpdateImage: (img, {bool recordUndo = true}) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            images: cur.images.map((e) => e.id == img.id ? img : e).toList(),
          ),
          recordUndo: recordUndo,
        );
      },
      onMoveImage: (id, delta) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            images: cur.images.map((e) {
              if (e.id != id) return e;
              return e.copyWith(
                x: (e.x + delta.dx).clamp(-e.width + 32, cur.width - 32),
                y: (e.y + delta.dy).clamp(-e.height + 32, cur.height - 32),
              );
            }).toList(),
          ),
          recordUndo: false,
        );
      },
      onResizeImage: (id, delta) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            images: cur.images.map((e) {
              if (e.id != id) return e;
              return e.copyWith(
                width: (e.width + delta.dx).clamp(48.0, cur.width),
                height: (e.height + delta.dy).clamp(48.0, cur.height),
              );
            }).toList(),
          ),
          recordUndo: false,
        );
      },
      onDeleteImage: (id) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(images: cur.images.where((e) => e.id != id).toList()),
        );
        setState(() => _selectedElementId = null);
      },
      onUpdateTape: (tape, {bool recordUndo = true}) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            tapes: cur.tapes.map((e) => e.id == tape.id ? tape : e).toList(),
          ),
          recordUndo: recordUndo,
        );
      },
      onMoveTape: (id, delta) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            tapes: cur.tapes.map((e) {
              if (e.id != id) return e;
              return e.copyWith(
                x: (e.x + delta.dx).clamp(-e.width + 24, cur.width - 24),
                y: (e.y + delta.dy).clamp(-e.height + 20, cur.height - 20),
              );
            }).toList(),
          ),
          recordUndo: false,
        );
      },
      onResizeTape: (id, delta) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            tapes: cur.tapes.map((e) {
              if (e.id != id) return e;
              return e.copyWith(
                width: (e.width + delta.dx).clamp(36.0, cur.width),
                height: (e.height + delta.dy).clamp(18.0, cur.height),
              );
            }).toList(),
          ),
          recordUndo: false,
        );
      },
      onDeleteTape: (id) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(tapes: cur.tapes.where((e) => e.id != id).toList()),
        );
        setState(() => _selectedElementId = null);
      },
      onToggleTapeReveal: (id) {
        final cur = _notebook.pages[index];
        _updateSinglePage(
          index,
          cur.copyWith(
            tapes: cur.tapes
                .map((t) => t.id == id ? t.copyWith(revealed: !t.revealed) : t)
                .toList(),
          ),
          recordUndo: false,
        );
      },
    );
  }

  Widget _buildLassoActionBar(ThemeData theme) {
    final hasInk = _selStrokes.isNotEmpty || _selShapes.isNotEmpty;
    final canScale = hasInk || _selImages.isNotEmpty;
    final canRecolor = hasInk || _selTexts.isNotEmpty || _selTapes.isNotEmpty;
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(28),
      color: theme.colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                'Drag inside box to move',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
            if (canScale) ...[
              IconButton(
                tooltip: 'Shrink ink, shapes and images by 15%',
                onPressed: () => _scaleLassoSelection(0.85),
                icon: const Icon(Icons.zoom_out_rounded, size: 20),
              ),
              IconButton(
                tooltip: 'Enlarge ink, shapes and images by 15%',
                onPressed: () => _scaleLassoSelection(1.15),
                icon: const Icon(Icons.zoom_in_rounded, size: 20),
              ),
            ],
            if (canRecolor)
              PopupMenuButton<int>(
                tooltip: 'Recolor ink, shapes, text and tape',
                onSelected: (val) async {
                  if (val == -1) {
                    final picked = await showFullColorPickerDialog(
                      context,
                      initialColor: _activeColor,
                      recentColors: _settings.recentColors,
                      title: 'Recolor Selection',
                    );
                    if (picked != null && mounted) {
                      _recolorLassoSelection(picked);
                    }
                  } else {
                    _recolorLassoSelection(val);
                  }
                },
                itemBuilder: (_) => [
                  for (final c in EditorToolDock.quickColors)
                    PopupMenuItem(
                      value: c,
                      child: Row(
                        children: [
                          CircleAvatar(backgroundColor: Color(c), radius: 10),
                          const SizedBox(width: 8),
                          const Text('Apply Color'),
                        ],
                      ),
                    ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: -1,
                    child: Row(
                      children: [
                        Icon(Icons.palette_outlined, size: 20),
                        SizedBox(width: 8),
                        Text('Custom Color...'),
                      ],
                    ),
                  ),
                ],
                icon: const Icon(Icons.palette_outlined, size: 20),
              ),
            IconButton(
              tooltip: 'Copy Selection',
              onPressed: () => _copyLassoSelection(duplicateImmediately: false),
              icon: const Icon(Icons.copy_rounded, size: 19),
            ),
            IconButton(
              tooltip: 'Duplicate',
              onPressed: () => _copyLassoSelection(duplicateImmediately: true),
              icon: const Icon(Icons.control_point_duplicate_rounded, size: 20),
            ),
            IconButton(
              tooltip: 'Delete Selected',
              onPressed: _deleteLassoSelection,
              icon: const Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: Colors.red,
              ),
            ),
            IconButton(
              tooltip: 'Done',
              onPressed: () => setState(_clearLassoSelection),
              icon: const Icon(Icons.check_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}
