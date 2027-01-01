//! Fuzzy scorer behind a small C ABI.
//!
//! All Unicode work (runes, case folding, word boundaries) happens in Dart, so this code only
//! compares integers. That is why the Rust and Dart backends always give the same results.
//!
//! A prepared text of `n` code points is `3 * n` integers: the code points, the folded code points,
//! and the word boundary bonus of each position. A prepared query of `m` code points is `2 * m`
//! integers: the code points and the folded ones. `offsets[k]..offsets[k + 1]` is the place of text
//! `k`, counted in code points.

use std::slice;

const ABI_VERSION: i32 = 2;
const NO_MATCH: i32 = -1;
const NEG_INF: i32 = -1_000_000_000;
const DP_CELL_LIMIT: usize = 16_384;

const MATCH_BASE: i32 = 10;
const PREFIX_BONUS: i32 = 20;
const CONSECUTIVE_BONUS: i32 = 18;
const EXACT_CASE_BONUS: i32 = 2;
const EXACT_MATCH_BONUS: i32 = 10;
const GAP_PENALTY: i32 = 1;
const MAX_LEADING_PENALTY: usize = 12;

struct Text<'a> {
    chars: &'a [i32],
    fold: &'a [i32],
    bonus: &'a [i32],
}

struct Query<'a> {
    chars: &'a [i32],
    fold: &'a [i32],
}

/// Buffers that are reused from one text to the next.
#[derive(Default)]
struct Scratch {
    dp: Vec<i32>,
    prev: Vec<i32>,
}

impl<'a> Text<'a> {
    fn new(data: &'a [i32]) -> Self {
        let n = data.len() / 3;
        Text { chars: &data[..n], fold: &data[n..2 * n], bonus: &data[2 * n..] }
    }

    fn char_bonus(&self, query: &Query, i: usize, j: usize) -> i32 {
        let mut bonus = MATCH_BASE;
        if self.chars[i] == query.chars[j] {
            bonus += EXACT_CASE_BONUS;
        }
        if j == 0 && i == 0 {
            bonus + PREFIX_BONUS
        } else if j == 0 {
            bonus + self.bonus[i] - i.min(MAX_LEADING_PENALTY) as i32
        } else {
            bonus + self.bonus[i]
        }
    }
}

fn is_subsequence(query: &[i32], text: &[i32]) -> bool {
    let mut qi = 0;
    for &c in text {
        if c == query[qi] {
            qi += 1;
            if qi == query.len() {
                return true;
            }
        }
    }
    false
}

/// Returns the score, or `NO_MATCH`. Fills `indices` (length `m`) when it is given.
fn fuzzy_match(
    query: &Query,
    text: &Text,
    scratch: &mut Scratch,
    indices: Option<&mut [i32]>,
) -> i32 {
    let m = query.fold.len();
    let n = text.fold.len();
    if m == 0 {
        return 0;
    }
    if m > n || !is_subsequence(query.fold, text.fold) {
        return NO_MATCH;
    }
    if m.saturating_mul(n) > DP_CELL_LIMIT {
        return greedy_match(query, text, indices);
    }

    let dp = &mut scratch.dp;
    let prev = &mut scratch.prev;
    dp.clear();
    dp.resize(m * n, NEG_INF);
    prev.clear();
    prev.resize(m * n, -1);

    for i in 0..n {
        if text.fold[i] == query.fold[0] {
            dp[i] = text.char_bonus(query, i, 0);
        }
    }

    // Each row keeps a running best of the row above, so a gap costs O(1).
    for j in 1..m {
        let row = j * n;
        let prev_row = (j - 1) * n;
        let mut running_best = NEG_INF;
        let mut running_idx = -1i32;

        for i in j..n {
            if i >= 2 {
                let aged =
                    if running_best > NEG_INF { running_best - GAP_PENALTY } else { NEG_INF };
                let score = dp[prev_row + i - 2];
                let fresh = if score > NEG_INF { score - GAP_PENALTY } else { NEG_INF };
                if fresh > NEG_INF && fresh >= aged {
                    running_best = fresh;
                    running_idx = (i - 2) as i32;
                } else {
                    running_best = aged;
                }
            }

            if text.fold[i] != query.fold[j] {
                continue;
            }

            let before = dp[prev_row + i - 1];
            let consec = if before > NEG_INF { before + CONSECUTIVE_BONUS } else { NEG_INF };
            let (best, from) = if consec > NEG_INF && consec >= running_best {
                (consec, (i - 1) as i32)
            } else if running_best > NEG_INF {
                (running_best, running_idx)
            } else {
                continue;
            };

            dp[row + i] = best + text.char_bonus(query, i, j);
            prev[row + i] = from;
        }
    }

    let last_row = (m - 1) * n;
    let mut best_score = NEG_INF;
    let mut best_end = 0usize;
    for i in (m - 1)..n {
        if dp[last_row + i] > best_score {
            best_score = dp[last_row + i];
            best_end = i;
        }
    }
    if best_score <= NEG_INF {
        return NO_MATCH;
    }

    if let Some(out) = indices {
        let mut cur = best_end as i32;
        for j in (0..m).rev() {
            out[j] = cur;
            cur = prev[j * n + cur as usize];
        }
    }

    let exact = if m == n { EXACT_MATCH_BONUS } else { 0 };
    (best_score + exact).max(0)
}

/// Takes the first possible position of each query character. Used for very long texts.
fn greedy_match(query: &Query, text: &Text, mut indices: Option<&mut [i32]>) -> i32 {
    let m = query.fold.len();
    let n = text.fold.len();
    let mut score = 0i32;
    let mut pos = 0usize;
    let mut last: Option<usize> = None;

    for j in 0..m {
        while pos < n && text.fold[pos] != query.fold[j] {
            pos += 1;
        }
        if let Some(l) = last {
            if pos == l + 1 {
                score += CONSECUTIVE_BONUS;
            } else {
                score -= (pos - l - 1) as i32 * GAP_PENALTY;
            }
        }
        score += text.char_bonus(query, pos, j);
        if let Some(out) = indices.as_deref_mut() {
            out[j] = pos as i32;
        }
        last = Some(pos);
        pos += 1;
    }

    if m == n {
        score += EXACT_MATCH_BONUS;
    }
    score.max(0)
}

/// # Safety
/// `ptr` must point to `len` readable integers, unless `len` is zero.
unsafe fn ints<'a>(ptr: *const i32, len: usize) -> &'a [i32] {
    if len == 0 {
        &[]
    } else {
        slice::from_raw_parts(ptr, len)
    }
}

/// The version of this C ABI. Dart checks it before it uses the library.
#[no_mangle]
pub extern "C" fn nfs_abi() -> i32 {
    ABI_VERSION
}

/// Writes the score of each of the `count` texts into `out_scores`.
///
/// # Safety
/// `data`, `offsets` (`count + 1` items) and `query` (`2 * m` items) must be prepared as described
/// at the top of this file, and `out_scores` must have room for `count` integers.
#[no_mangle]
pub unsafe extern "C" fn nfs_scores(
    data: *const i32,
    offsets: *const i32,
    count: usize,
    query: *const i32,
    m: usize,
    out_scores: *mut i32,
) {
    if count == 0 {
        return;
    }
    let offsets = ints(offsets, count + 1);
    let data = ints(data, 3 * offsets[count] as usize);
    let (chars, fold) = ints(query, 2 * m).split_at(m);
    let query = Query { chars, fold };
    let out = slice::from_raw_parts_mut(out_scores, count);
    let mut scratch = Scratch::default();
    for (k, score) in out.iter_mut().enumerate() {
        let text = Text::new(&data[3 * offsets[k] as usize..3 * offsets[k + 1] as usize]);
        *score = fuzzy_match(&query, &text, &mut scratch, None);
    }
}

/// Writes the `m` matched positions of each text named in `ids` into `out_indices`.
///
/// # Safety
/// As for [`nfs_scores`]. Every id must be below `count` and name a text that matches the query,
/// and `out_indices` must have room for `k * m` integers.
#[no_mangle]
pub unsafe extern "C" fn nfs_indices(
    data: *const i32,
    offsets: *const i32,
    count: usize,
    query: *const i32,
    m: usize,
    ids: *const i32,
    k: usize,
    out_indices: *mut i32,
) {
    if count == 0 || m == 0 || k == 0 {
        return;
    }
    let offsets = ints(offsets, count + 1);
    let data = ints(data, 3 * offsets[count] as usize);
    let (chars, fold) = ints(query, 2 * m).split_at(m);
    let query = Query { chars, fold };
    let out = slice::from_raw_parts_mut(out_indices, k * m);
    let mut scratch = Scratch::default();
    for (id, indices) in ints(ids, k).iter().zip(out.chunks_mut(m)) {
        let id = *id as usize;
        let text = Text::new(&data[3 * offsets[id] as usize..3 * offsets[id + 1] as usize]);
        fuzzy_match(&query, &text, &mut scratch, Some(indices));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// ASCII only, which needs no folding or boundaries for these checks.
    fn run(query: &str, text: &str) -> (i32, Vec<i32>) {
        let q: Vec<i32> = query.chars().chain(query.chars()).map(|c| c as i32).collect();
        let mut t: Vec<i32> = text.chars().chain(text.chars()).map(|c| c as i32).collect();
        let n = text.len();
        t.resize(3 * n, 0);
        let (chars, fold) = q.split_at(query.len());
        let mut indices = vec![0; query.len()];
        let score = fuzzy_match(
            &Query { chars, fold },
            &Text::new(&t),
            &mut Scratch::default(),
            Some(&mut indices),
        );
        (score, indices)
    }

    #[test]
    fn exact_match() {
        assert_eq!(run("abc", "abc"), (10 + 2 + 20 + 2 * (12 + 18) + 10, vec![0, 1, 2]));
    }

    #[test]
    fn no_match_and_empty_query() {
        assert_eq!(run("x", "abc").0, NO_MATCH);
        assert_eq!(run("abcd", "abc").0, NO_MATCH);
        assert_eq!(run("", "").0, 0);
    }

    #[test]
    fn long_text_uses_the_greedy_path() {
        let text = format!("a{}b", "z".repeat(10_000));
        assert_eq!(run("ab", &text), (0, vec![0, 10_001]));
    }
}
