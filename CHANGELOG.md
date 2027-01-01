## 0.1.0

- Initial release of `native_fuzzy_search`.
- Zero-dependency Rust `cdylib` (`nfs_score`, `nfs_match_indices`) with exact UTF-8 Unicode scalar matching.
- Dart Native Assets build hook (`hook/build.dart`) targeting Android, iOS, Linux, macOS, and Windows with clean Web/unsupported handling.
- Pure-Dart exact-parity scorer (`scorer_dart.dart`) with automatic fallback via conditional exports.
- Public API: `FuzzyConfig`, `FuzzyMatch<T>`, `FuzzyIndex<T>`, `fuzzyScore`, and `fuzzyMatchIndices`.
