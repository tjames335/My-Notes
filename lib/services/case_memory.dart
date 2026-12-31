import '../models/ink_models.dart';
import 'handwriting_recognizer.dart';
import 'storage_service.dart';

/// Belongs to the same undo step as the visible page edit. Retains only
/// affected word keys and snapshots sharing immutable letter descriptors.
class CaseEdit {
  int? _epoch;
  late LetterCaseProfile _before, _after;
  late Map<String, String?> _oldWords, _newWords;
}

/// A single instance is shared by English and Auto. Only recent hits and
/// misses are cached. Evicting a cache entry never removes its SQLite row.
class CaseMemory {
  CaseMemory(this._storage);

  final StorageService _storage;
  var profile = LetterCaseProfile();
  int _epoch = 0;
  final _cache = <String, String?>{};
  final _pending = <String, String?>{};
  static const _cacheSize = 256;
  Future<void>? _opening;
  Future<void> _writes = Future.value();
  bool _available = false;
  bool _started = false;
  bool _hasWords = false;
  int _savedRevision = 0;
  int _generation = 0;

  Future<void> prepare() {
    _started = true;
    return _opening ??= _open();
  }

  Future<void> _open() async {
    try {
      final state = await _storage.openCaseMemory();
      profile.load(state.shapes);
      _hasWords = state.hasWords;
      _available = true;
    } catch (_) {
      // A failed migration must not overwrite the original profile.
      try {
        profile.load(await _storage.readLetterShapes());
      } catch (_) {
        // Recognition can still proceed without personalization.
      }
      _opening = null;
    }
  }

  Future<T> _serialize<T>(Future<T> Function() change) {
    final result = _writes.then((_) => change());
    _writes = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> reset() => _serialize(() async {
    await prepare();
    if (!_available) throw StateError('Case memory unavailable');
    await _storage.resetCaseMemory();
    _generation++;
    _epoch++;
    profile = LetterCaseProfile();
    _cache.clear();
    _pending.clear();
    _hasWords = false;
    _savedRevision = profile.shapeRevision;
  });

  void _cachePattern(String key, String? pattern) {
    _cache.remove(key);
    _cache[key] = pattern;
    if (_cache.length > _cacheSize) _cache.remove(_cache.keys.first);
  }

  Future<bool> learn(
    List<InkStroke> ink,
    String before,
    String after, {
    bool learnShapes = true,
    CaseEdit? edit,
  }) => _serialize(() async {
    await prepare();
    if (!_available) return false;
    final next = profile.snapshot();
    final changes = <String, String?>{};
    if (!next.learn(
      ink,
      before,
      after,
      updates: changes,
      learnShapes: learnShapes,
    )) {
      return false;
    }
    if (edit != null) {
      final missing = changes.keys
          .where((k) => !_pending.containsKey(k) && !_cache.containsKey(k))
          .toList();
      final Map<String, String> found;
      try {
        found = _hasWords && missing.isNotEmpty
            ? await _storage.casePatterns(missing)
            : {};
      } catch (_) {
        return false;
      }
      edit._oldWords = {
        for (final key in changes.keys)
          key: _pending.containsKey(key)
              ? _pending[key]
              : _cache.containsKey(key)
              ? _cache[key]
              : found[key],
      };
      edit._newWords = changes;
      edit._before = profile;
      edit._after = next;
      edit._epoch = _epoch;
    }
    return _commit(next, changes);
  });

  Future<bool> restore(CaseEdit edit, {required bool redo}) =>
      _serialize(() async {
        // A reset invalidates earlier history, even if Undo is pressed later.
        if (edit._epoch != _epoch) return true;
        return _commit(
          redo ? edit._after : edit._before,
          redo ? edit._newWords : edit._oldWords,
          forceShapes: true,
        );
      });

  Future<bool> _commit(
    LetterCaseProfile next,
    Map<String, String?> changes, {
    bool forceShapes = false,
  }) async {
    profile = next;
    _generation++;
    _pending.addAll(changes);
    _hasWords = _hasWords || _pending.isNotEmpty;
    changes.forEach(_cachePattern);
    try {
      await _storage.saveCaseMemory(
        forceShapes || profile.shapeRevision != _savedRevision
            ? profile.toJson()
            : null,
        _pending,
      );
      _pending.clear();
      _savedRevision = profile.shapeRevision;
      return true;
    } catch (_) {
      _savedRevision = -1;
      return false;
    }
  }

  Future<Map<String, String>?> lookup(Iterable<String> readings) async {
    await _writes;
    if (!_started) return null;
    await prepare();
    if (!_available || !_hasWords) return null;
    final keys = readings.expand(LetterCaseProfile.wordKeys).toSet();
    final generation = _generation;
    final patterns = <String, String>{};
    final missing = <String>[];
    for (final key in keys) {
      if (!_pending.containsKey(key) && !_cache.containsKey(key)) {
        missing.add(key);
        continue;
      }
      final value = _pending.containsKey(key) ? _pending[key] : _cache[key];
      if (value != null) patterns[key] = value;
    }
    if (missing.isEmpty) return patterns;
    try {
      final found = await _storage.casePatterns(missing);
      if (_generation != generation) return lookup(readings);
      patterns.addAll(found);
      for (final key in missing) {
        _cachePattern(key, found[key]);
      }
    } catch (_) {
      // Failed reads are not cached as misses.
      if (_generation != generation) return lookup(readings);
    }
    return patterns;
  }
}
