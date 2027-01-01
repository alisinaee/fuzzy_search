# How it works

1. `add` turns the text into numbers, once, in Dart: its runes, their lower case forms, and a bonus for each position that starts a word.
2. `search` turns the query into numbers the same way.
3. The scorer only compares these numbers. It exists twice: `native/src/lib.rs` and `lib/src/scorer_dart.dart`. Because Dart does all Unicode work, both give the same results.
4. With Rust, all texts are copied once into one block of native memory and searched with one call. The block is freed when the list changes, or by the garbage collector.
5. Results are sorted in Dart. Positions are computed only for the returned results.

If the library is missing, the first check fails once per isolate and Dart is used from then on. `fuzzyScore` and `fuzzyMatchIndices` always use Dart.

## Scoring

Each matched character scores 10, plus 2 for the same case. Bonuses: 20 at the start of the text, 14 after a separator such as `_` or a space, 12 for a capital after a small letter, 18 for a match next to the previous one, 10 when all characters match. Each skipped character costs 1, and up to 12 for those before the first match. A score is never below 0.

When query length times text length is over 16,384, the first possible positions are taken instead of the best ones.
