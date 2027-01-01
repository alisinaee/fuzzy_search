# native_fuzzy_search

Rust-backed Dart Native Assets fuzzy search with exact Unicode parity and an automatic pure-Dart fallback for Web and unsupported targets.

## Features

- **Zero-dependency Rust core** (`native/`): pure `std` `cdylib` compiled via Dart Native Assets (`hook/build.dart`).
- **Exact Unicode scalar parity**: Rust FFI and pure-Dart backends produce identical scores and rune-level match indices across ASCII, accented Latin, Persian/Arabic, CJK, and emoji.
- **Smart ranking**: rewards exact matches, prefixes, word boundaries (`_`, `-`, `/`, spaces, punctuation), camelCase transitions, consecutive runs, and exact-case hits while penalizing gaps.
- **Automatic fallback**: seamlessly uses pure Dart on Web/WASM or when `preferNative: false` or the native library is unavailable.
- **Typed index API**: `FuzzyIndex<T>` supports custom `textOf` extractors, `minScore`, `limit`, and deterministic tie-breaking.

## Installation

```yaml
dependencies:
  native_fuzzy_search: ^0.1.0
```

Requirements:
- Dart SDK `>=3.10.0 <4.0.0`
- Rust toolchain (`cargo` / `rustc`) on `PATH` when building native targets (falls back to pure Dart if unavailable).

## Usage

```dart
import 'package:native_fuzzy_search/native_fuzzy_search.dart';

void main() {
  final index = FuzzyIndex<String>()
    ..addAll([
      'foo_bar',
      'fooBar',
      'foobar',
      'hello_world',
      'سلام دنیا',
    ]);

  print('Active backend: ${index.activeBackend}'); // 'rust_ffi' or 'dart'

  for (final match in index.search('fb', limit: 3)) {
    print('${match.text}: score=${match.score}, indices=${match.indices}');
  }

  final score = fuzzyScore('سد', 'سلام دنیا');
  final indices = fuzzyMatchIndices('سد', 'سلام دنیا');
  print('Persian match: score=$score, indices=$indices');
}
```

## API

- `FuzzyConfig({caseSensitive = false, minScore = 0, preferNative = true})`
- `FuzzyMatch<T>({item, text, score, indices})`
- `FuzzyIndex<T>({config, textOf})`
  - `add`, `addAll`, `remove`, `clear`, `length`, `isEmpty`
  - `search(query, {limit, minScore})`
  - `activeBackend` (`'rust_ffi'` or `'dart'`)
- `fuzzyScore(query, text, {caseSensitive, preferNative})` -> `int` (`-1` on no match, `>= 0` on match)
- `fuzzyMatchIndices(query, text, {caseSensitive, preferNative})` -> `List<int>?` (`null` on no match)

## Author

Ali Sinaee (`ali_sinaee <alisinaiasl@gmail.com>`)

## License

MIT — see [LICENSE](LICENSE).
