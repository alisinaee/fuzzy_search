# Changelog

## 0.1.0

First release.

- `FuzzyIndex` searches a list of your own objects and returns ranked matches.
- `fuzzyScore` and `fuzzyMatchIndices` for a single pair of strings.
- `matchRanges` and `FuzzyMatch.ranges` give `String` offsets for highlighting.
- Searches in Rust when a build hook can compile it, and in Dart otherwise, with the same results. A failed Rust build is a warning, never a build error.
