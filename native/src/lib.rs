//! Zero-dependency Unicode fuzzy search scorer exposed via a C ABI.

use std::slice;
use std::str;

const NO_MATCH: i32 = -1;
const NEG_INF: i32 = -1_000_000_000;
const DP_CELL_LIMIT: usize = 16_384;

const MATCH_BASE: i32 = 10;
const PREFIX_BONUS: i32 = 20;
const WORD_BOUNDARY_BONUS: i32 = 14;
const CAMEL_CASE_BONUS: i32 = 12;
const CONSECUTIVE_BONUS: i32 = 18;
const EXACT_CASE_BONUS: i32 = 2;
const EXACT_MATCH_BONUS: i32 = 10;
const GAP_PENALTY: i32 = 1;
const MAX_LEADING_PENALTY: i32 = 12;

#[inline]
fn fold_char(c: char, case_sensitive: bool) -> char {
    if case_sensitive {
        c
    } else if c.is_ascii_uppercase() {
        c.to_ascii_lowercase()
    } else if c.is_ascii() {
        c
    } else {
        c.to_lowercase().next().unwrap_or(c)
    }
}

#[inline]
fn is_separator(c: char) -> bool {
    matches!(
        c,
        '_' | '-'
            | '/'
            | '\\'
            | '.'
            | ' '
            | '\t'
            | '\n'
            | '\r'
            | ':'
            | ';'
            | ','
            | '('
            | ')'
            | '['
            | ']'
            | '{'
            | '}'
    )
}

#[inline]
fn is_upper(c: char) -> bool {
    if c.is_ascii() {
        c.is_ascii_uppercase()
    } else {
        c.to_lowercase().next().unwrap_or(c) != c
    }
}

#[inline]
fn is_lower(c: char) -> bool {
    if c.is_ascii() {
        c.is_ascii_lowercase()
    } else {
        c.to_uppercase().next().unwrap_or(c) != c
    }
}

#[inline]
fn boundary_bonus(prev: char, cur: char) -> i32 {
    if is_separator(prev) && !is_separator(cur) {
        WORD_BOUNDARY_BONUS
    } else if is_lower(prev) && is_upper(cur) {
        CAMEL_CASE_BONUS
    } else {
        0
    }
}

#[inline]
fn char_bonus(text: &[char], query: &[char], i: usize, j: usize) -> i32 {
    let mut bonus = MATCH_BASE;
    if text[i] == query[j] {
        bonus += EXACT_CASE_BONUS;
    }
    if j == 0 {
        if i == 0 {
            bonus += PREFIX_BONUS;
        } else {
            let leading = (i as i32).min(MAX_LEADING_PENALTY);
            bonus += boundary_bonus(text[i - 1], text[i]) - leading;
        }
    } else if i > 0 {
        bonus += boundary_bonus(text[i - 1], text[i]);
    }
    bonus
}

fn is_subsequence(query_fold: &[char], text_fold: &[char]) -> bool {
    let mut qi = 0;
    for &tc in text_fold {
        if tc == query_fold[qi] {
            qi += 1;
            if qi == query_fold.len() {
                return true;
            }
        }
    }
    false
}

/// Core fuzzy matcher operating on UTF-8 string slices.
///
/// Returns `(score, indices)` on match, or `None` if `query` is not a
/// subsequence of `text`.
pub fn fuzzy_match(query: &str, text: &str, case_sensitive: bool) -> Option<(i32, Vec<i32>)> {
    if query.is_empty() {
        return Some((0, Vec::new()));
    }

    let query_chars: Vec<char> = query.chars().collect();
    let text_chars: Vec<char> = text.chars().collect();
    let m = query_chars.len();
    let n = text_chars.len();

    if m > n {
        return None;
    }

    let query_fold: Vec<char> = query_chars
        .iter()
        .map(|&c| fold_char(c, case_sensitive))
        .collect();
    let text_fold: Vec<char> = text_chars
        .iter()
        .map(|&c| fold_char(c, case_sensitive))
        .collect();

    if !is_subsequence(&query_fold, &text_fold) {
        return None;
    }

    if m.saturating_mul(n) > DP_CELL_LIMIT {
        return Some(greedy_match(
            &query_chars,
            &text_chars,
            &query_fold,
            &text_fold,
        ));
    }

    let mut dp = vec![NEG_INF; m * n];
    let mut prev = vec![-1i32; m * n];

    // Base row: j = 0.
    for i in 0..n {
        if text_fold[i] == query_fold[0] {
            dp[i] = char_bonus(&text_chars, &query_chars, i, 0);
        }
    }

    // DP rows: j = 1..m using O(1) aged prefix-max for gap transitions.
    for j in 1..m {
        let row = j * n;
        let prev_row = (j - 1) * n;
        let mut running_best = NEG_INF;
        let mut running_idx = -1i32;

        for i in j..n {
            if i >= 2 {
                let aged = if running_best > NEG_INF {
                    running_best - GAP_PENALTY
                } else {
                    NEG_INF
                };
                let fresh_score = dp[prev_row + (i - 2)];
                let fresh = if fresh_score > NEG_INF {
                    fresh_score - GAP_PENALTY
                } else {
                    NEG_INF
                };
                if fresh > NEG_INF && fresh >= aged {
                    running_best = fresh;
                    running_idx = (i - 2) as i32;
                } else {
                    running_best = aged;
                }
            }

            if text_fold[i] != query_fold[j] {
                continue;
            }

            let consec_prev = dp[prev_row + (i - 1)];
            let consec = if consec_prev > NEG_INF {
                consec_prev + CONSECUTIVE_BONUS
            } else {
                NEG_INF
            };

            let (best_prev, best_idx) = if consec > NEG_INF && consec >= running_best {
                (consec, (i - 1) as i32)
            } else if running_best > NEG_INF {
                (running_best, running_idx)
            } else {
                continue;
            };

            dp[row + i] = best_prev + char_bonus(&text_chars, &query_chars, i, j);
            prev[row + i] = best_idx;
        }
    }

    let last_row = (m - 1) * n;
    let mut best_score = NEG_INF;
    let mut best_end = 0usize;
    for i in (m - 1)..n {
        let s = dp[last_row + i];
        if s > best_score {
            best_score = s;
            best_end = i;
        }
    }

    if best_score <= NEG_INF {
        return None;
    }

    let mut indices = vec![0i32; m];
    let mut cur = best_end as i32;
    for j in (0..m).rev() {
        indices[j] = cur;
        cur = prev[j * n + (cur as usize)];
    }

    let exact_bonus = if m == n { EXACT_MATCH_BONUS } else { 0 };
    let final_score = (best_score + exact_bonus).max(0);
    Some((final_score, indices))
}

fn greedy_match(
    query_chars: &[char],
    text_chars: &[char],
    query_fold: &[char],
    text_fold: &[char],
) -> (i32, Vec<i32>) {
    let m = query_chars.len();
    let n = text_chars.len();
    let mut indices = Vec::with_capacity(m);
    let mut score = 0i32;
    let mut pos = 0usize;
    let mut prev_match: Option<usize> = None;

    for j in 0..m {
        while pos < n && text_fold[pos] != query_fold[j] {
            pos += 1;
        }
        if let Some(p) = prev_match {
            if pos == p + 1 {
                score += CONSECUTIVE_BONUS;
            } else {
                score -= ((pos - p - 1) as i32) * GAP_PENALTY;
            }
        }
        score += char_bonus(text_chars, query_chars, pos, j);
        indices.push(pos as i32);
        prev_match = Some(pos);
        pos += 1;
    }

    if m == n {
        score += EXACT_MATCH_BONUS;
    }
    (score.max(0), indices)
}

unsafe fn bytes_to_str<'a>(ptr: *const u8, len: usize) -> Option<&'a str> {
    if len == 0 {
        return Some("");
    }
    if ptr.is_null() {
        return None;
    }
    let bytes = slice::from_raw_parts(ptr, len);
    str::from_utf8(bytes).ok()
}

/// Computes the fuzzy match score between UTF-8 `query` and `text`.
///
/// Returns `-1` when `query` does not match `text` (or on invalid input),
/// and a non-negative score otherwise.
///
/// # Safety
///
/// When `query_len > 0`, `query` must be valid for reads of `query_len` bytes.
/// When `text_len > 0`, `text` must be valid for reads of `text_len` bytes.
#[no_mangle]
pub unsafe extern "C" fn nfs_score(
    query: *const u8,
    query_len: usize,
    text: *const u8,
    text_len: usize,
    case_sensitive: i32,
) -> i32 {
    let Some(q) = bytes_to_str(query, query_len) else {
        return NO_MATCH;
    };
    let Some(t) = bytes_to_str(text, text_len) else {
        return NO_MATCH;
    };
    match fuzzy_match(q, t, case_sensitive != 0) {
        Some((score, _)) => score,
        None => NO_MATCH,
    }
}

/// Computes matched Unicode scalar indices between UTF-8 `query` and `text`.
///
/// Writes up to `out_cap` indices into `out_indices` when `out_indices` is
/// non-null. Returns the total number of matched indices (equal to the scalar
/// length of `query`), or `-1` on no match or invalid input.
///
/// # Safety
///
/// When `query_len > 0`, `query` must be valid for reads of `query_len` bytes.
/// When `text_len > 0`, `text` must be valid for reads of `text_len` bytes.
/// When `out_cap > 0` and `out_indices` is non-null, `out_indices` must be
/// valid for writes of `out_cap` `i32` elements.
#[no_mangle]
pub unsafe extern "C" fn nfs_match_indices(
    query: *const u8,
    query_len: usize,
    text: *const u8,
    text_len: usize,
    case_sensitive: i32,
    out_indices: *mut i32,
    out_cap: usize,
) -> i32 {
    let Some(q) = bytes_to_str(query, query_len) else {
        return NO_MATCH;
    };
    let Some(t) = bytes_to_str(text, text_len) else {
        return NO_MATCH;
    };
    let Some((_, indices)) = fuzzy_match(q, t, case_sensitive != 0) else {
        return NO_MATCH;
    };
    if !out_indices.is_null() && out_cap > 0 {
        let count = indices.len().min(out_cap);
        let out = slice::from_raw_parts_mut(out_indices, count);
        out.copy_from_slice(&indices[..count]);
    }
    indices.len() as i32
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn empty_query_matches_with_zero() {
        assert_eq!(fuzzy_match("", "hello", false), Some((0, vec![])));
        assert_eq!(fuzzy_match("", "", false), Some((0, vec![])));
    }

    #[test]
    fn non_matching_returns_none() {
        assert_eq!(fuzzy_match("xyz", "hello", false), None);
        assert_eq!(fuzzy_match("abcdef", "abc", false), None);
        assert_eq!(fuzzy_match("F", "foo", true), None);
    }

    #[test]
    fn prefix_exact_and_consecutive_ranking() {
        let exact = fuzzy_match("abc", "abc", false).unwrap().0;
        let prefix = fuzzy_match("abc", "abcdef", false).unwrap().0;
        let boundary = fuzzy_match("abc", "a_b_c", false).unwrap().0;
        let offset = fuzzy_match("abc", "xabc", false).unwrap().0;
        let scattered = fuzzy_match("abc", "axbxc", false).unwrap().0;
        assert!(exact > prefix);
        assert!(prefix > boundary);
        assert!(boundary > offset);
        assert!(offset > scattered);
    }

    #[test]
    fn word_boundary_and_camel_case_indices() {
        let (s_snake, idx_snake) = fuzzy_match("fb", "foo_bar", false).unwrap();
        let (s_camel, idx_camel) = fuzzy_match("fb", "fooBar", false).unwrap();
        let (s_plain, idx_plain) = fuzzy_match("fb", "foobar", false).unwrap();
        assert_eq!(idx_snake, vec![0, 4]);
        assert_eq!(idx_camel, vec![0, 3]);
        assert_eq!(idx_plain, vec![0, 3]);
        assert!(s_snake > s_camel);
        assert!(s_camel > s_plain);
    }

    #[test]
    fn dp_prefers_boundary_over_earlier_plain_match() {
        let (_, idx) = fuzzy_match("fb", "af_foo_bar", false).unwrap();
        assert_eq!(idx, vec![3, 7]);
    }

    #[test]
    fn unicode_persian_and_accented() {
        let (score, idx) = fuzzy_match("سد", "سلام دنیا", false).unwrap();
        assert!(score > 0);
        assert_eq!(idx, vec![0, 5]);

        let (accent_score, accent_idx) = fuzzy_match("é", "Café", false).unwrap();
        assert!(accent_score >= 0);
        assert_eq!(accent_idx, vec![3]);

        let (folded_score, folded_idx) = fuzzy_match("é", "CAFÉ", false).unwrap();
        assert!(folded_score >= 0);
        assert_eq!(folded_idx, vec![3]);
        assert!(fuzzy_match("é", "CAFÉ", true).is_none());
    }

    #[test]
    fn c_abi_round_trip() {
        let q = "fb";
        let t = "foo_bar";
        let mut buf = [0i32; 4];
        unsafe {
            let s = nfs_score(q.as_ptr(), q.len(), t.as_ptr(), t.len(), 0);
            let n = nfs_match_indices(
                q.as_ptr(),
                q.len(),
                t.as_ptr(),
                t.len(),
                0,
                buf.as_mut_ptr(),
                buf.len(),
            );
            assert!(s > 0);
            assert_eq!(n, 2);
            assert_eq!(&buf[..2], &[0, 4]);
            assert_eq!(nfs_score(std::ptr::null(), 0, t.as_ptr(), t.len(), 0), 0);
            assert_eq!(nfs_score(q.as_ptr(), q.len(), std::ptr::null(), 1, 0), -1);
            assert_eq!(
                nfs_match_indices(q.as_ptr(), q.len(), t.as_ptr(), t.len(), 1, std::ptr::null_mut(), 0),
                2
            );
        }
    }

    #[test]
    fn large_input_greedy_fallback() {
        let query = "ab".repeat(50);
        let text = format!("{}{}", "z".repeat(100), "ab".repeat(50));
        let (score, idx) = fuzzy_match(&query, &text, false).unwrap();
        assert!(score > 0);
        assert_eq!(idx.len(), 100);
        assert_eq!(idx[0], 100);
        assert_eq!(idx[99], 199);
    }

    #[test]
    fn far_apart_match_clamps_to_zero() {
        let text = format!("a{}b", "z".repeat(200));
        let (score, idx) = fuzzy_match("ab", &text, false).unwrap();
        assert_eq!(score, 0);
        assert_eq!(idx, vec![0, 201]);
    }
}
