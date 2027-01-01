/// The pure Dart scorer, and the preparation of texts and queries for both backends.
///
/// All Unicode work happens here, so that the Rust code only compares integers.
library;

import 'dart:math' as math;
import 'dart:typed_data';

const int _noMatch = -1;
const int _negInf = -1000000000;
const int _dpCellLimit = 16384;

const int _matchBase = 10;
const int _prefixBonus = 20;
const int _wordBoundaryBonus = 14;
const int _camelCaseBonus = 12;
const int _consecutiveBonus = 18;
const int _exactCaseBonus = 2;
const int _exactMatchBonus = 10;
const int _gapPenalty = 1;
const int _maxLeadingPenalty = 12;

// Reused from one text to the next. Safe because scoring is synchronous and isolates do not
// share it.
final Int32List _dp = Int32List(_dpCellLimit);
final Int32List _prev = Int32List(_dpCellLimit);

int _lower(int r) {
  if (r < 0x80) {
    return r >= 0x41 && r <= 0x5A ? r + 32 : r;
  }
  final lower = String.fromCharCode(r).toLowerCase();
  return lower.isEmpty ? r : lower.runes.first;
}

bool _isSeparator(int r) {
  return r == 0x5F || // '_'
      r == 0x2D || // '-'
      r == 0x2F || // '/'
      r == 0x5C || // '\'
      r == 0x2E || // '.'
      r == 0x20 || // ' '
      r == 0x09 || // '\t'
      r == 0x0A || // '\n'
      r == 0x0D || // '\r'
      r == 0x3A || // ':'
      r == 0x3B || // ';'
      r == 0x2C || // ','
      r == 0x28 || // '('
      r == 0x29 || // ')'
      r == 0x5B || // '['
      r == 0x5D || // ']'
      r == 0x7B || // '{'
      r == 0x7D; // '}'
}

bool _isUpper(int r) => _lower(r) != r;

bool _isLower(int r) {
  if (r < 0x80) {
    return r >= 0x61 && r <= 0x7A;
  }
  final upper = String.fromCharCode(r).toUpperCase();
  return (upper.isEmpty ? r : upper.runes.first) != r;
}

int _boundaryBonus(int prev, int cur) {
  if (_isSeparator(prev) && !_isSeparator(cur)) {
    return _wordBoundaryBonus;
  }
  if (_isLower(prev) && _isUpper(cur)) {
    return _camelCaseBonus;
  }
  return 0;
}

/// [text] as `3 * n` integers for its `n` runes: the runes, the folded runes, and the word
/// boundary bonus of each position.
Int32List prepareText(String text, bool caseSensitive) {
  final runes = text.runes.toList(growable: false);
  final n = runes.length;
  final data = Int32List(3 * n);
  for (var i = 0; i < n; i++) {
    final r = runes[i];
    data[i] = r;
    data[n + i] = caseSensitive ? r : _lower(r);
    if (i > 0) {
      data[2 * n + i] = _boundaryBonus(runes[i - 1], r);
    }
  }
  return data;
}

/// [query] as `2 * m` integers for its `m` runes: the runes and the folded runes.
Int32List prepareQuery(String query, bool caseSensitive) {
  final runes = query.runes.toList(growable: false);
  final m = runes.length;
  final data = Int32List(2 * m);
  for (var i = 0; i < m; i++) {
    data[i] = runes[i];
    data[m + i] = caseSensitive ? runes[i] : _lower(runes[i]);
  }
  return data;
}

int _charBonus(Int32List text, Int32List query, int n, int i, int j) {
  var bonus = _matchBase;
  if (text[i] == query[j]) {
    bonus += _exactCaseBonus;
  }
  if (j == 0) {
    if (i == 0) {
      return bonus + _prefixBonus;
    }
    bonus -= math.min(i, _maxLeadingPenalty);
  }
  return bonus + text[2 * n + i];
}

/// Returns the score of a prepared [query] against a prepared [text], or `-1` when it does not
/// match. Fills [indices], of the query's rune length, when it is given.
int scorePrepared(Int32List query, Int32List text, [Int32List? indices]) {
  final m = query.length ~/ 2;
  final n = text.length ~/ 3;
  if (m == 0) {
    return 0;
  }
  if (m > n) {
    return _noMatch;
  }

  var qi = 0;
  for (var i = n; i < 2 * n && qi < m; i++) {
    if (text[i] == query[m + qi]) {
      qi++;
    }
  }
  if (qi < m) {
    return _noMatch;
  }

  if (m * n > _dpCellLimit) {
    return _greedyMatch(query, text, indices);
  }

  final dp = _dp..fillRange(0, m * n, _negInf);
  final prev = _prev..fillRange(0, m * n, -1);

  for (var i = 0; i < n; i++) {
    if (text[n + i] == query[m]) {
      dp[i] = _charBonus(text, query, n, i, 0);
    }
  }

  for (var j = 1; j < m; j++) {
    final row = j * n;
    final prevRow = (j - 1) * n;
    var runningBest = _negInf;
    var runningIdx = -1;

    for (var i = j; i < n; i++) {
      if (i >= 2) {
        final aged = runningBest > _negInf ? runningBest - _gapPenalty : _negInf;
        final score = dp[prevRow + (i - 2)];
        final fresh = score > _negInf ? score - _gapPenalty : _negInf;
        if (fresh > _negInf && fresh >= aged) {
          runningBest = fresh;
          runningIdx = i - 2;
        } else {
          runningBest = aged;
        }
      }

      if (text[n + i] != query[m + j]) {
        continue;
      }

      final before = dp[prevRow + (i - 1)];
      final consec = before > _negInf ? before + _consecutiveBonus : _negInf;

      final int best;
      final int from;
      if (consec > _negInf && consec >= runningBest) {
        best = consec;
        from = i - 1;
      } else if (runningBest > _negInf) {
        best = runningBest;
        from = runningIdx;
      } else {
        continue;
      }

      dp[row + i] = best + _charBonus(text, query, n, i, j);
      prev[row + i] = from;
    }
  }

  final lastRow = (m - 1) * n;
  var bestScore = _negInf;
  var bestEnd = 0;
  for (var i = m - 1; i < n; i++) {
    final s = dp[lastRow + i];
    if (s > bestScore) {
      bestScore = s;
      bestEnd = i;
    }
  }
  if (bestScore <= _negInf) {
    return _noMatch;
  }

  if (indices != null) {
    var cur = bestEnd;
    for (var j = m - 1; j >= 0; j--) {
      indices[j] = cur;
      cur = prev[j * n + cur];
    }
  }

  return math.max(0, bestScore + (m == n ? _exactMatchBonus : 0));
}

int _greedyMatch(Int32List query, Int32List text, Int32List? indices) {
  final m = query.length ~/ 2;
  final n = text.length ~/ 3;
  var score = 0;
  var pos = 0;
  int? last;

  for (var j = 0; j < m; j++) {
    while (pos < n && text[n + pos] != query[m + j]) {
      pos++;
    }
    if (last != null) {
      if (pos == last + 1) {
        score += _consecutiveBonus;
      } else {
        score -= (pos - last - 1) * _gapPenalty;
      }
    }
    score += _charBonus(text, query, n, pos, j);
    indices?[j] = pos;
    last = pos;
    pos++;
  }

  if (m == n) {
    score += _exactMatchBonus;
  }
  return math.max(0, score);
}

/// The fuzzy match score from pure Dart, or `-1` on no match.
int dartFuzzyScore(String query, String text, {bool caseSensitive = false}) {
  return scorePrepared(prepareQuery(query, caseSensitive), prepareText(text, caseSensitive));
}

/// The matched rune indices from pure Dart, or `null` on no match.
List<int>? dartFuzzyMatchIndices(String query, String text, {bool caseSensitive = false}) {
  final prepared = prepareQuery(query, caseSensitive);
  final indices = Int32List(prepared.length ~/ 2);
  final score = scorePrepared(prepared, prepareText(text, caseSensitive), indices);
  return score < 0 ? null : indices;
}
