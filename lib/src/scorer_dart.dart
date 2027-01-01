import 'dart:math' as math;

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

/// Pure-Dart fuzzy match result matching the Rust native implementation.
final class DartFuzzyResult {
  /// Creates a [DartFuzzyResult] with the computed [score] and [indices].
  const DartFuzzyResult(this.score, this.indices);

  /// Non-negative fuzzy match score.
  final int score;

  /// Matched Unicode scalar (rune) indices within the target text.
  final List<int> indices;
}

int _foldRune(int r, bool caseSensitive) {
  if (caseSensitive) {
    return r;
  }
  if (r >= 0x41 && r <= 0x5A) {
    return r + 32;
  }
  if (r < 0x80) {
    return r;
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

bool _isUpper(int r) {
  if (r < 0x80) {
    return r >= 0x41 && r <= 0x5A;
  }
  final lower = String.fromCharCode(r).toLowerCase();
  return (lower.isEmpty ? r : lower.runes.first) != r;
}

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

int _charBonus(List<int> text, List<int> query, int i, int j) {
  var bonus = _matchBase;
  if (text[i] == query[j]) {
    bonus += _exactCaseBonus;
  }
  if (j == 0) {
    if (i == 0) {
      bonus += _prefixBonus;
    } else {
      final leading = math.min(i, _maxLeadingPenalty);
      bonus += _boundaryBonus(text[i - 1], text[i]) - leading;
    }
  } else if (i > 0) {
    bonus += _boundaryBonus(text[i - 1], text[i]);
  }
  return bonus;
}

bool _isSubsequence(List<int> queryFold, List<int> textFold) {
  var qi = 0;
  for (var i = 0; i < textFold.length; i++) {
    if (textFold[i] == queryFold[qi]) {
      qi++;
      if (qi == queryFold.length) {
        return true;
      }
    }
  }
  return false;
}

/// Computes the exact score and matched rune indices using pure Dart.
///
/// Returns `null` if [query] is not a subsequence of [text].
DartFuzzyResult? dartFuzzyMatch(
  String query,
  String text, {
  bool caseSensitive = false,
}) {
  if (query.isEmpty) {
    return const DartFuzzyResult(0, <int>[]);
  }

  final queryRunes = query.runes.toList(growable: false);
  final textRunes = text.runes.toList(growable: false);
  final m = queryRunes.length;
  final n = textRunes.length;

  if (m > n) {
    return null;
  }

  final queryFold = List<int>.generate(
    m,
    (i) => _foldRune(queryRunes[i], caseSensitive),
    growable: false,
  );
  final textFold = List<int>.generate(
    n,
    (i) => _foldRune(textRunes[i], caseSensitive),
    growable: false,
  );

  if (!_isSubsequence(queryFold, textFold)) {
    return null;
  }

  if (m * n > _dpCellLimit) {
    return _greedyMatch(queryRunes, textRunes, queryFold, textFold);
  }

  final dp = List<int>.filled(m * n, _negInf);
  final prev = List<int>.filled(m * n, -1);

  for (var i = 0; i < n; i++) {
    if (textFold[i] == queryFold[0]) {
      dp[i] = _charBonus(textRunes, queryRunes, i, 0);
    }
  }

  for (var j = 1; j < m; j++) {
    final row = j * n;
    final prevRow = (j - 1) * n;
    var runningBest = _negInf;
    var runningIdx = -1;

    for (var i = j; i < n; i++) {
      if (i >= 2) {
        final aged = runningBest > _negInf
            ? runningBest - _gapPenalty
            : _negInf;
        final freshScore = dp[prevRow + (i - 2)];
        final fresh = freshScore > _negInf ? freshScore - _gapPenalty : _negInf;
        if (fresh > _negInf && fresh >= aged) {
          runningBest = fresh;
          runningIdx = i - 2;
        } else {
          runningBest = aged;
        }
      }

      if (textFold[i] != queryFold[j]) {
        continue;
      }

      final consecPrev = dp[prevRow + (i - 1)];
      final consec = consecPrev > _negInf
          ? consecPrev + _consecutiveBonus
          : _negInf;

      final int bestPrev;
      final int bestIdx;
      if (consec > _negInf && consec >= runningBest) {
        bestPrev = consec;
        bestIdx = i - 1;
      } else if (runningBest > _negInf) {
        bestPrev = runningBest;
        bestIdx = runningIdx;
      } else {
        continue;
      }

      dp[row + i] = bestPrev + _charBonus(textRunes, queryRunes, i, j);
      prev[row + i] = bestIdx;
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
    return null;
  }

  final indices = List<int>.filled(m, 0);
  var cur = bestEnd;
  for (var j = m - 1; j >= 0; j--) {
    indices[j] = cur;
    cur = prev[j * n + cur];
  }

  final exactBonus = m == n ? _exactMatchBonus : 0;
  final finalScore = math.max(0, bestScore + exactBonus);
  return DartFuzzyResult(finalScore, indices);
}

DartFuzzyResult _greedyMatch(
  List<int> queryRunes,
  List<int> textRunes,
  List<int> queryFold,
  List<int> textFold,
) {
  final m = queryRunes.length;
  final n = textRunes.length;
  final indices = List<int>.filled(m, 0);
  var score = 0;
  var pos = 0;
  int? prevMatch;

  for (var j = 0; j < m; j++) {
    while (pos < n && textFold[pos] != queryFold[j]) {
      pos++;
    }
    if (prevMatch != null) {
      if (pos == prevMatch + 1) {
        score += _consecutiveBonus;
      } else {
        score -= (pos - prevMatch - 1) * _gapPenalty;
      }
    }
    score += _charBonus(textRunes, queryRunes, pos, j);
    indices[j] = pos;
    prevMatch = pos;
    pos++;
  }

  if (m == n) {
    score += _exactMatchBonus;
  }
  return DartFuzzyResult(math.max(0, score), indices);
}

/// Computes the fuzzy match score using pure Dart, returning `-1` on no match.
int dartFuzzyScore(String query, String text, {bool caseSensitive = false}) {
  return dartFuzzyMatch(query, text, caseSensitive: caseSensitive)?.score ??
      _noMatch;
}

/// Computes matched Unicode scalar indices using pure Dart, returning `null`
/// on no match.
List<int>? dartFuzzyMatchIndices(
  String query,
  String text, {
  bool caseSensitive = false,
}) {
  return dartFuzzyMatch(query, text, caseSensitive: caseSensitive)?.indices;
}
