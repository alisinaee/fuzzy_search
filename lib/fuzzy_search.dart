/// Fuzzy search with a Rust core and a pure Dart fallback that gives the same results.
///
/// Use [FuzzyIndex] to search a list, and [fuzzyScore] for a single pair of strings.
library;

import 'dart:typed_data';

// The stub is used where dart:ffi does not exist, such as on the web.
import 'src/backend_stub.dart' if (dart.library.ffi) 'src/backend_ffi.dart';
import 'src/scorer_dart.dart';

/// Turns matched rune [indices] of [text] into ranges that work with [String.substring].
///
/// Each range runs from `start` up to, but not including, `end`, in UTF-16 code units. Matched
/// characters next to each other share one range. [indices] must be in ascending order, as
/// [fuzzyMatchIndices] returns them.
List<({int start, int end})> matchRanges(String text, List<int> indices) {
  final ranges = <({int start, int end})>[];
  final runes = text.runes.iterator;
  var rune = -1;
  for (final index in indices) {
    while (rune < index) {
      if (!runes.moveNext()) {
        return ranges;
      }
      rune++;
    }
    final start = runes.rawIndex;
    final end = start + runes.currentSize;
    if (ranges.isNotEmpty && ranges.last.end == start) {
      ranges.last = (start: ranges.last.start, end: end);
    } else {
      ranges.add((start: start, end: end));
    }
  }
  return ranges;
}

/// Configuration options for [FuzzyIndex].
final class FuzzyConfig {
  /// Creates a [FuzzyConfig].
  const FuzzyConfig({this.caseSensitive = false, this.minScore = 0, this.preferNative = true});

  /// Whether matching distinguishes letter case.
  final bool caseSensitive;

  /// Default minimum score threshold for [FuzzyIndex.search].
  final int minScore;

  /// Whether to use the Rust backend when it is available. Set it to false to force Dart.
  final bool preferNative;
}

/// A single ranked fuzzy search result from [FuzzyIndex.search].
final class FuzzyMatch<T> {
  /// Creates a [FuzzyMatch].
  const FuzzyMatch({
    required this.item,
    required this.text,
    required this.score,
    required this.indices,
  });

  /// The indexed item associated with [text].
  final T item;

  /// The searchable text matched against the query.
  final String text;

  /// Non-negative fuzzy match score (higher is better).
  final int score;

  /// The matched positions in [text], counted in runes (Unicode code points).
  ///
  /// These are not [String] offsets. Use [ranges] with [String.substring] or `TextSpan`.
  final List<int> indices;

  /// The matched parts of [text] in UTF-16 code units, for [String.substring].
  List<({int start, int end})> get ranges => matchRanges(text, indices);

  @override
  String toString() => 'FuzzyMatch(item: $item, text: "$text", score: $score, indices: $indices)';
}

final class _IndexEntry<T> {
  _IndexEntry(this.item, this.text, this.data);

  final T item;
  final String text;
  final Int32List data;
}

/// A list of items that you can search.
///
/// The text of each item is read and prepared once, when it is added.
///
/// After a search with the Rust backend the index owns native memory. The garbage collector frees
/// it. Such an index cannot be sent to another isolate: build the index in the isolate that
/// searches it.
final class FuzzyIndex<T> {
  /// Creates an empty index. [textOf] gives the searchable text of an item; without it the item's
  /// `toString()` is used.
  FuzzyIndex({this.config = const FuzzyConfig(), String Function(T item)? textOf})
    : _textOf = textOf ?? _defaultTextOf;

  /// Configuration used by this index.
  final FuzzyConfig config;

  final String Function(T item) _textOf;
  final List<_IndexEntry<T>> _entries = <_IndexEntry<T>>[];

  // The native copy of all texts. Made by the first search after a change.
  NativeTexts? _native;

  static String _defaultTextOf<T>(T item) => item.toString();

  bool get _useNative => config.preferNative && isNativeBackendAvailable;

  /// The backend that [search] uses: `'rust_ffi'` or `'dart'`.
  String get activeBackend => _useNative ? 'rust_ffi' : 'dart';

  /// The number of indexed items.
  int get length => _entries.length;

  /// Whether the index contains no items.
  bool get isEmpty => _entries.isEmpty;

  /// Adds [item]. [text] replaces its searchable text.
  void add(T item, {String? text}) {
    final value = text ?? _textOf(item);
    _entries.add(_IndexEntry<T>(item, value, prepareText(value, config.caseSensitive)));
    _dropNative();
  }

  /// Adds all [items].
  void addAll(Iterable<T> items) {
    for (final item in items) {
      add(item);
    }
  }

  /// Removes the first added entry whose item equals [item]. Later equal entries stay.
  ///
  /// This looks at the items one by one. Returns `true` if an entry was removed.
  bool remove(T item) {
    for (var i = 0; i < _entries.length; i++) {
      if (_entries[i].item == item) {
        _entries.removeAt(i);
        _dropNative();
        return true;
      }
    }
    return false;
  }

  /// Removes all entries.
  void clear() {
    _entries.clear();
    _dropNative();
  }

  void _dropNative() {
    _native?.dispose();
    _native = null;
  }

  /// Returns the items that match [query], best first.
  ///
  /// Order: score from high to low, then shorter text, then text, then the order in which the
  /// items were added. An empty query matches everything with score 0.
  ///
  /// [minScore] replaces [FuzzyConfig.minScore]. [limit] is the most results to return.
  List<FuzzyMatch<T>> search(String query, {int? limit, int? minScore}) {
    if (_entries.isEmpty || (limit != null && limit <= 0)) {
      return <FuzzyMatch<T>>[];
    }
    final threshold = minScore ?? config.minScore;
    final prepared = prepareQuery(query, config.caseSensitive);
    final m = prepared.length ~/ 2;

    final NativeTexts? native = _useNative && m > 0
        ? _native ??= NativeTexts([for (final e in _entries) e.data])
        : null;
    final Int32List scores;
    if (native != null) {
      scores = native.scores(prepared);
    } else {
      scores = Int32List(_entries.length);
      for (var i = 0; i < _entries.length; i++) {
        scores[i] = scorePrepared(prepared, _entries[i].data);
      }
    }

    var ids = <int>[
      for (var i = 0; i < scores.length; i++)
        if (scores[i] >= 0 && scores[i] >= threshold) i,
    ];
    ids.sort((a, b) {
      final byScore = scores[b].compareTo(scores[a]);
      if (byScore != 0) {
        return byScore;
      }
      final first = _entries[a].text;
      final second = _entries[b].text;
      final byLength = first.length.compareTo(second.length);
      if (byLength != 0) {
        return byLength;
      }
      final byText = first.compareTo(second);
      return byText != 0 ? byText : a.compareTo(b);
    });
    if (limit != null && ids.length > limit) {
      ids = ids.sublist(0, limit);
    }

    // Positions are only needed for the results that are returned.
    final Int32List? all = native?.indices(prepared, ids);
    return List<FuzzyMatch<T>>.generate(ids.length, (k) {
      final entry = _entries[ids[k]];
      final Int32List indices;
      if (all != null) {
        indices = all.sublist(k * m, (k + 1) * m);
      } else {
        indices = Int32List(m);
        scorePrepared(prepared, entry.data, indices);
      }
      return FuzzyMatch<T>(
        item: entry.item,
        text: entry.text,
        score: scores[ids[k]],
        indices: indices,
      );
    });
  }
}

/// Returns the score of [query] in [text], or `-1` when it does not match.
///
/// It matches when all characters of [query] appear in [text] in the same order. This runs in
/// Dart, because one pair is too little work to pay for a native call. To search many texts, use
/// [FuzzyIndex].
int fuzzyScore(String query, String text, {bool caseSensitive = false}) =>
    dartFuzzyScore(query, text, caseSensitive: caseSensitive);

/// Returns where [query] matched in [text], counted in runes (Unicode code points).
///
/// Returns `null` when [query] does not match, and an empty list when it is empty. Use
/// [matchRanges] to turn the result into [String] offsets.
List<int>? fuzzyMatchIndices(String query, String text, {bool caseSensitive = false}) =>
    dartFuzzyMatchIndices(query, text, caseSensitive: caseSensitive);
