part of 'handwriting_recognizer.dart';

/// Model scores are costs, comparable only inside a single recognition pass.
/// Use ranks when the model returns identical or missing scores.
class CaseEvidence {
  CaseEvidence(this.profile, this.text, List<Map<String, double>> passes) {
    for (final pass in passes) {
      if (pass.isEmpty) continue;
      final best = pass.values.first;
      for (final (rank, entry) in pass.entries.indexed) {
        final word = entry.key;
        if (word.length != text.length ||
            word.toLowerCase() != text.toLowerCase()) {
          continue;
        }
        final cost = math.max(0.0, entry.value - best);
        final weight = 1.0 / ((1 + rank) * (1 + cost));
        _votes[word] = (_votes[word] ?? 0) + weight;
      }
    }
  }

  final LetterCaseProfile profile;
  final String text;
  final _votes = <String, double>{};
  final _features = <int, _LetterShape>{};
  final uncertain = <int, String>{};

  bool competes(int index) =>
      _votes.keys.any((word) => word[index] != text[index]);

  bool closeMatch(int index) =>
      competes(index) && support(index, text[index]).abs() < .12;

  double support(int index, String current) {
    if (!competes(index)) return 0;
    double sum = 0, total = 0;
    for (final vote in _votes.entries) {
      sum += vote.key[index] == current ? vote.value : -vote.value;
      total += vote.value;
    }
    return total == 0 ? 0 : .2 * sum / total;
  }

  ({String text, List<String> options}) decide(
    List<InkStroke> ink, {
    Map<String, String>? patterns,
  }) {
    final inferred = HandwritingRecognizer.restoreEnglishCase(ink, [
      text,
      ..._votes.keys,
    ], evidence: this);
    final remembered = profile._rememberedLetters(
      text,
      patterns ?? profile._words,
    );
    // A preference can break a close tie, never replace a confident letter.
    // For joined ink there may be no reliable letter boundaries. Offer
    // the remembered form alongside the reading instead of forcing it.
    final letters = inferred.split('');
    final suggestions = <int, String>{};
    for (final entry in remembered.entries) {
      final i = entry.key;
      if (uncertain.containsKey(i) && closeMatch(i)) {
        letters[i] = entry.value;
        uncertain.remove(i);
      } else if (!_features.containsKey(i) && entry.value != inferred[i]) {
        suggestions[i] = entry.value;
      }
    }
    final corrected = letters.join();
    // Joined strokes can make segmentation impossible. When passes disagree
    // equally, surface the actual readings instead of guessing a boundary.
    if (_features.isEmpty && _votes.length > 1 && inferred == text) {
      final ranked = _votes.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      if (ranked[0].value == ranked[1].value) {
        final choices = ranked.map((e) => e.key).toSet();
        final preferred = corrected.split('');
        suggestions.forEach((i, value) => preferred[i] = value);
        final best = ranked.first.value;
        final tied = ranked.where((item) => item.value == best);
        final preference = preferred.join();
        final coversTie = tied.every((item) {
          for (var i = 0; i < corrected.length; i++) {
            if (item.key[i] != corrected[i] && !remembered.containsKey(i)) {
              return false;
            }
          }
          return true;
        });
        if (remembered.isNotEmpty && coversTie && _votes[preference] == best) {
          return (text: preference, options: const []);
        }
        if (suggestions.isNotEmpty) choices.add(preferred.join());
        return (text: '', options: choices.toList());
      }
    }
    uncertain.addAll(suggestions);
    if (uncertain.isEmpty) return (text: corrected, options: const <String>[]);
    final alternative = corrected.split('');
    for (final entry in uncertain.entries) {
      alternative[entry.key] = entry.value;
    }
    final options = <String>{corrected, alternative.join()};
    for (final word in _votes.keys) {
      final variant = corrected.split('');
      for (final i in uncertain.keys) {
        variant[i] = word[i];
      }
      options.add(variant.join());
    }
    return (text: '', options: options.toList());
  }
}

/// A compact shape descriptor, independent of notebook position and pen size.
/// Store coarse ink density, direction, curvature and relative vertical metrics.
class _LetterShape {
  _LetterShape(this.values);
  final List<double> values;
  static const _side = 8;
  static const _length = _side * _side + 9;

  factory _LetterShape.fromFeatures(
    _GlyphFeatures features,
    double top,
    double drop,
    double height,
  ) {
    final cells = List<double>.filled(_side * _side, 0);
    const size = HandwritingRecognizer._gridSize;
    for (var i = 0; i < features.grid.length; i++) {
      final row = (i ~/ size) * _side ~/ size;
      final col = (i % size) * _side ~/ size;
      cells[row * _side + col] += features.grid[i];
    }
    final norm = math.sqrt(cells.fold<double>(0, (s, x) => s + x * x));
    return _LetterShape([
      for (final cell in cells) cell / math.max(norm, 1e-8),
      ...features.dirHist,
      features.curvature,
      features.aspect / (1 + features.aspect),
      top,
      drop,
      height,
    ]);
  }

  static double curvature(List<List<Offset>> paths) {
    double turn = 0;
    for (final path in paths) {
      Offset? previous;
      for (var i = 1; i < path.length; i++) {
        final d = path[i] - path[i - 1];
        if (d.distanceSquared == 0) continue;
        if (previous != null) {
          turn += math
              .atan2(
                previous.dx * d.dy - previous.dy * d.dx,
                previous.dx * d.dx + previous.dy * d.dy,
              )
              .abs();
        }
        previous = d;
      }
    }
    return turn / (turn + math.pi);
  }

  double squaredDistance(_LetterShape other) {
    var distance = 0.0;
    for (var i = 0; i < values.length; i++) {
      final delta = values[i] - other.values[i];
      distance += delta * delta;
    }
    return distance;
  }

  // Smooth neighboring grid cells so a stroke crossing a cell boundary
  // doesn't look like an entirely different letter. Keep the original
  // grid for precise matches and for compatibility with saved examples.
  late final List<double> _smooth = _blur();
  List<double> _blur() {
    final grid = List<double>.filled(_side * _side, 0);
    for (var y = 0; y < _side; y++) {
      for (var x = 0; x < _side; x++) {
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            final row = y + dy, col = x + dx;
            if (row < 0 || col < 0 || row >= _side || col >= _side) continue;
            grid[y * _side + x] +=
                values[row * _side + col] *
                (dx == 0 ? 2 : 1) *
                (dy == 0 ? 2 : 1);
          }
        }
      }
    }
    final length = math.sqrt(grid.fold<double>(0, (s, x) => s + x * x));
    return [for (final x in grid) x / math.max(length, 1e-8)];
  }

  double similarity(_LetterShape other) {
    final raw = squaredDistance(other);
    final exact = math.exp(-4 * raw);
    if (exact > .99) return exact;
    var distance = 0.0;
    // Allow a small horizontal drift per row for a different slant.
    // Penalize the shift and include cells moved outside the grid.
    for (var row = 0; row < _side; row++) {
      var best = double.infinity;
      for (var shift = -2; shift <= 2; shift++) {
        var error = .004 * shift * shift;
        for (var x = -2; x < _side + 2; x++) {
          final col = x + shift;
          final a = x < 0 || x >= _side ? 0.0 : _smooth[row * _side + x];
          final b = col < 0 || col >= _side
              ? 0.0
              : other._smooth[row * _side + col];
          error += (a - b) * (a - b);
        }
        best = math.min(best, error);
      }
      distance += best;
    }
    for (var i = _smooth.length; i < values.length; i++) {
      final delta = values[i] - other.values[i];
      // Direction bins can change abruptly with a small change of slant.
      distance += delta * delta * (i < _smooth.length + 4 ? .035 : .8);
    }
    final tolerant = (1 - distance / .35).clamp(0.0, 1.0);
    return math.max(exact, tolerant);
  }
}

/// Shape examples stay in memory. The live recognizer supplies word patterns
/// for the current line only. Standalone profiles also read the old JSON.
class LetterCaseProfile {
  final _samples = <String, List<_LetterShape>>{};
  final _words = <String, String>{};
  static const _capacity = 16;
  int _shapeRevision = 0;
  int get shapeRevision => _shapeRevision;
  static final _letter = RegExp('[A-Za-z]');
  static final _tokens = RegExp(r"\b[A-Za-z]+(?:['\u2019-][A-Za-z]+)*\b");
  static Iterable<RegExpMatch> _wordsIn(String text) => _tokens
      .allMatches(text)
      .where((m) => m[0]!.length >= 2 && m[0]!.length <= 48);
  static final _keyFormat = RegExp(r'^[0-9a-f]{64}$');
  static final _patternFormat = RegExp(r'^[01]{2,48}$');

  // Shape descriptors are immutable. Copy only their small bucket lists.
  LetterCaseProfile snapshot() {
    final copy = LetterCaseProfile();
    _samples.forEach((label, rows) => copy._samples[label] = [...rows]);
    copy._words.addAll(_words);
    copy._shapeRevision = _shapeRevision;
    return copy;
  }

  void clear() {
    _samples.clear();
    _words.clear();
  }

  static String _key(String word) => sha256
      .convert(word.replaceAll('\u2019', "'").toLowerCase().codeUnits)
      .toString();

  static Iterable<String> wordKeys(String text) =>
      _wordsIn(text).map((match) => _key(match[0]!));

  // A complete reading supplies the letter order even when a cursive
  // stroke cannot safely be divided into individual letter shapes.
  Map<int, String> _rememberedLetters(
    String text,
    Map<String, String> patterns,
  ) {
    final result = <int, String>{};
    if (patterns.isEmpty) return result;
    for (final match in _wordsIn(text)) {
      final word = match[0]!;
      final pattern = patterns[_key(word)];
      if (pattern == null || pattern.length != word.length) continue;
      for (var i = 0; i < word.length; i++) {
        if (!_letter.hasMatch(word[i])) continue;
        result[match.start + i] = pattern[i] == '1'
            ? word[i].toUpperCase()
            : word[i].toLowerCase();
      }
    }
    return result;
  }

  bool _learnWords(String before, String after, Map<String, String?>? updates) {
    final forms = <String, Set<String>>{};
    final changed = <String>{};
    for (final match in _wordsIn(after)) {
      final word = match[0]!;
      final key = _key(word);
      forms.putIfAbsent(key, () => {}).add(word.replaceAll('\u2019', "'"));
      if (word != before.substring(match.start, match.end)) changed.add(key);
    }
    var learned = false;
    for (final key in changed) {
      // Different casing in the same edit gives no single preference.
      final word = forms[key]!.singleOrNull;
      final pattern = word?.codeUnits
          .map((c) => c >= 65 && c <= 90 ? '1' : '0')
          .join();
      if (updates != null) {
        updates[key] = pattern;
      } else if (pattern != null) {
        _words[key] = pattern;
      } else if (_words.remove(key) == null) {
        continue;
      }
      learned = true;
    }
    return learned;
  }

  double _vote(String lower, _LetterShape shape) {
    double closest(String label) => (_samples[label] ?? const <_LetterShape>[])
        .map(shape.similarity)
        .fold(0.0, math.max);
    return closest(lower.toUpperCase()) - closest(lower);
  }

  bool learn(
    List<InkStroke> ink,
    String before,
    String after, {
    Map<String, String?>? updates,
    bool learnShapes = true,
  }) {
    if (!ink.any((s) => s.points.isNotEmpty) ||
        before == after ||
        before.length != after.length ||
        before.toLowerCase() != after.toLowerCase()) {
      return false;
    }
    for (var i = 0; i < before.length; i++) {
      if (before[i] != after[i] &&
          (!_letter.hasMatch(before[i]) || !_letter.hasMatch(after[i]))) {
        return false;
      }
    }
    if (!learnShapes) return _learnWords(before, after, updates);
    final evidence = CaseEvidence(this, before, []);
    HandwritingRecognizer.restoreEnglishCase(ink, [before], evidence: evidence);
    var changed = _learnWords(before, after, updates);
    for (final entry in evidence._features.entries) {
      final index = entry.key;
      if (before[index] == after[index]) continue;
      final label = after[index];
      // A subsequent explicit correction supersedes an identical example.
      for (final key in [label.toLowerCase(), label.toUpperCase()]) {
        _samples[key]?.removeWhere(
          (s) => s.squaredDistance(entry.value) < .0025,
        );
      }
      final bucket = _samples.putIfAbsent(label, () => []);
      bucket.add(entry.value);
      if (bucket.length > _capacity) bucket.removeAt(0);
      _shapeRevision++;
      changed = true;
    }
    return changed;
  }

  Map<String, dynamic> toJson() => {
    if (_words.isNotEmpty) 'words': Map<String, String>.of(_words),
    for (final pair in _samples.entries)
      if (pair.value.isNotEmpty)
        pair.key: [
          for (final shape in pair.value)
            [for (final x in shape.values) (x * 1000).round()],
        ],
  };

  void load(Map<String, dynamic> data) {
    clear();
    final words = data['words'];
    if (words is Map) {
      for (final entry in words.entries) {
        final key = entry.key, pattern = entry.value;
        if (key is String &&
            _keyFormat.hasMatch(key) &&
            pattern is String &&
            _patternFormat.hasMatch(pattern)) {
          _words[key] = pattern;
        }
      }
    }
    for (final pair in data.entries) {
      if (!RegExp(r'^[A-Za-z]$').hasMatch(pair.key) || pair.value is! List) {
        continue;
      }
      for (final row in (pair.value as List).take(_capacity)) {
        if (row is! List ||
            row.length != _LetterShape._length ||
            row.any((n) => n is! int || n.abs() > 5000)) {
          continue;
        }
        _samples
            .putIfAbsent(pair.key, () => [])
            .add(_LetterShape([for (final n in row) (n as int) / 1000]));
      }
    }
  }
}
