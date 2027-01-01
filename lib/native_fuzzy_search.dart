/// Rust-backed Dart Native Assets fuzzy search with Unicode parity and an
/// automatic pure-Dart fallback for Web and unsupported targets.
library;

import 'src/backend.dart' as backend;

/// Configuration options for [FuzzyIndex].
final class FuzzyConfig {
  /// Creates a [FuzzyConfig].
  const FuzzyConfig({
    this.caseSensitive = false,
    this.minScore = 0,
    this.preferNative = true,
  });

  /// Whether matching distinguishes letter case.
  final bool caseSensitive;

  /// Default minimum score threshold for [FuzzyIndex.search].
  final int minScore;

  /// Whether to use the Rust FFI backend when available.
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

  /// Matched Unicode scalar (rune) indices within [text].
  final List<int> indices;

  @override
  String toString() =>
      'FuzzyMatch(item: $item, text: "$text", score: $score, indices: $indices)';
}

final class _IndexEntry<T> {
  _IndexEntry(this.item, this.text);

  final T item;
  final String text;
}

/// In-memory fuzzy search index backed by Rust FFI with pure-Dart fallback.
final class FuzzyIndex<T> {
  /// Creates a [FuzzyIndex] with the given [config] and optional text
  /// extractor [textOf].
  ///
  /// When [textOf] is omitted, each item's [Object.toString] representation is
  /// indexed.
  FuzzyIndex({
    this.config = const FuzzyConfig(),
    String Function(T item)? textOf,
  }) : _textOf = textOf ?? _defaultTextOf;

  /// Configuration used by this index.
  final FuzzyConfig config;

  final String Function(T item) _textOf;
  final List<_IndexEntry<T>> _entries = <_IndexEntry<T>>[];

  static String _defaultTextOf<T>(T item) => item.toString();

  /// The active execution backend name: `'rust_ffi'` or `'dart'`.
  String get activeBackend =>
      backend.activeBackendName(preferNative: config.preferNative);

  /// The number of indexed items.
  int get length => _entries.length;

  /// Whether the index contains no items.
  bool get isEmpty => _entries.isEmpty;

  /// Adds a single [item] to the index, optionally overriding its searchable
  /// [text].
  void add(T item, {String? text}) {
    _entries.add(_IndexEntry<T>(item, text ?? _textOf(item)));
  }

  /// Adds all [items] to the index using the configured text extractor.
  void addAll(Iterable<T> items) {
    for (final item in items) {
      add(item);
    }
  }

  /// Removes the first entry whose item equals [item].
  ///
  /// Returns `true` if an entry was removed.
  bool remove(T item) {
    for (var i = 0; i < _entries.length; i++) {
      if (_entries[i].item == item) {
        _entries.removeAt(i);
        return true;
      }
    }
    return false;
  }

  /// Removes all entries from the index.
  void clear() {
    _entries.clear();
  }

  /// Searches indexed items for [query] and returns matches sorted by score
  /// descending, then text length ascending, then text lexicographically.
  ///
  /// If [minScore] is omitted, [FuzzyConfig.minScore] is used. If [limit] is
  /// provided, at most [limit] matches are returned.
  List<FuzzyMatch<T>> search(String query, {int? limit, int? minScore}) {
    if (limit != null && limit <= 0) {
      return <FuzzyMatch<T>>[];
    }
    final threshold = minScore ?? config.minScore;
    final matches = <FuzzyMatch<T>>[];

    for (final entry in _entries) {
      final score = backend.backendScore(
        query,
        entry.text,
        caseSensitive: config.caseSensitive,
        preferNative: config.preferNative,
      );
      if (score < 0 || score < threshold) {
        continue;
      }
      final indices =
          backend.backendMatchIndices(
            query,
            entry.text,
            caseSensitive: config.caseSensitive,
            preferNative: config.preferNative,
          ) ??
          const <int>[];
      matches.add(
        FuzzyMatch<T>(
          item: entry.item,
          text: entry.text,
          score: score,
          indices: indices,
        ),
      );
    }

    matches.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) {
        return byScore;
      }
      final byLength = a.text.length.compareTo(b.text.length);
      if (byLength != 0) {
        return byLength;
      }
      return a.text.compareTo(b.text);
    });

    if (limit != null && matches.length > limit) {
      return matches.sublist(0, limit);
    }
    return matches;
  }
}

/// Computes the fuzzy match score for [query] against [text].
///
/// Returns `-1` when [query] does not match [text], and a non-negative integer
/// score otherwise.
int fuzzyScore(
  String query,
  String text, {
  bool caseSensitive = false,
  bool preferNative = true,
}) {
  return backend.backendScore(
    query,
    text,
    caseSensitive: caseSensitive,
    preferNative: preferNative,
  );
}

/// Computes the matched Unicode scalar (rune) indices of [query] within [text].
///
/// Returns `null` when [query] does not match [text], or an empty list when
/// [query] is empty.
List<int>? fuzzyMatchIndices(
  String query,
  String text, {
  bool caseSensitive = false,
  bool preferNative = true,
}) {
  return backend.backendMatchIndices(
    query,
    text,
    caseSensitive: caseSensitive,
    preferNative: preferNative,
  );
}
