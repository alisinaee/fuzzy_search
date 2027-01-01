<h1 align="center">fuzzy_search</h1>

<p align="center">
  <b>Find items from a few typed letters.</b><br>
  Ranked fuzzy search for Dart and Flutter, in Rust when it can be built and in Dart when it cannot.
</p>

<p align="center">
  <a href="https://pub.dev/packages/fuzzy_search"><img src="https://img.shields.io/pub/v/fuzzy_search?label=pub&color=B45309" alt="pub version"></a>
  <a href="https://pub.dev/packages/fuzzy_search/score"><img src="https://img.shields.io/pub/points/fuzzy_search" alt="pub points"></a>
  <a href="https://pub.dev/packages/fuzzy_search/score"><img src="https://img.shields.io/pub/likes/fuzzy_search" alt="pub likes"></a>
  <a href="https://github.com/alisinaee/fuzzy_search/actions/workflows/ci.yml"><img src="https://github.com/alisinaee/fuzzy_search/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/platforms-android%20%7C%20ios%20%7C%20web%20%7C%20macos%20%7C%20windows%20%7C%20linux-blue" alt="platforms">
  <a href="https://github.com/alisinaee/fuzzy_search/blob/main/LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
  <a href="https://alisinaee.github.io/packages/"><img src="https://img.shields.io/badge/more%20packages-Ali%20Sinaee-B45309?logo=dart&logoColor=white" alt="More Flutter & Dart packages by Ali Sinaee"></a>
</p>

<p align="center">
  <b><a href="https://github.com/alisinaee/fuzzy_search/blob/main/example/example.md">Copy a recipe</a></b>
  &nbsp;&middot;&nbsp;
  <b><a href="https://github.com/alisinaee/fuzzy_search/blob/main/doc/how-it-works.md">How it works</a></b>
  &nbsp;&middot;&nbsp;
  <b><a href="https://alisinaee.github.io/packages/">More Flutter packages</a></b>
</p>

## Why

`contains` finds only text typed exactly, and does not rank.

| | Without this package | With this package |
| --- | --- | --- |
| `usp` finds `user_settings_page` | No | Yes |
| Best match first | You write it | Done |
| Which letters to highlight | You write it | `match.ranges` |

**Do not use it** when you need typo tolerance (every typed character must be there, in order), word stemming or full-text search in documents, search over data that stays in a database, or language rules: `ي` and `ی`, `ك` and `ک`, composed and decomposed accents are different characters here. Normalise your text and query first if you need them to match.

## Contents

- [Quick start](#quick-start)
- [Recipes](#recipes)
- [Options](#options)
- [The Rust library](#the-rust-library)
- [Speed](#speed)
- [Troubleshooting](#troubleshooting)
- [What is tested](#what-is-tested)

## Quick start

```bash
dart pub add fuzzy_search    # or: flutter pub add fuzzy_search
```

```dart
import 'package:fuzzy_search/fuzzy_search.dart';

void main() {
  final index = FuzzyIndex<String>()..addAll(['user_settings_page', 'userProfile', 'سلام دنیا']);

  for (final match in index.search('usp', limit: 10)) {
    print('${match.text} ${match.score} ${match.ranges}');
  }
}
```

## Recipes

### Search your own objects

```dart
final index = FuzzyIndex<User>(textOf: (user) => user.name)..addAll(users);
final found = index.search(query, limit: 20).map((match) => match.item).toList();
```

### Highlight the matches in Flutter

`match.indices` counts **runes** (Unicode code points), not UTF-16 code units, so do not pass it to `substring`. Use `match.ranges`, which holds UTF-16 offsets. A range can end inside an emoji or before an accent mark, so highlight whole characters:

```dart
class HighlightedText extends StatelessWidget {
  const HighlightedText(this.match, {super.key, this.textDirection});

  final FuzzyMatch<Object?> match;
  final TextDirection? textDirection;

  @override
  Widget build(BuildContext context) {
    final highlight = TextStyle(color: Theme.of(context).colorScheme.primary);
    final ranges = match.ranges;
    final spans = <TextSpan>[];
    final buffer = StringBuffer();
    var offset = 0;
    var next = 0;
    var marked = false;

    void flush() {
      if (buffer.isEmpty) return;
      spans.add(TextSpan(text: buffer.toString(), style: marked ? highlight : null));
      buffer.clear();
    }

    // One user-visible character at a time, so an emoji or an accent is never cut in two.
    for (final character in match.text.characters) {
      final end = offset + character.length;
      while (next < ranges.length && ranges[next].end <= offset) {
        next++;
      }
      final hit = next < ranges.length && ranges[next].start < end;
      if (hit != marked) {
        flush();
        marked = hit;
      }
      buffer.write(character);
      offset = end;
    }
    flush();

    return Text.rich(
      TextSpan(children: spans),
      textDirection: textDirection,
      style: const TextStyle(fontSize: 28),
    );
  }
}
```

Change the colour, not the font weight: a weight change can break the joining of Persian and Arabic letters.

### Big lists

A search runs on the calling thread. With 100,000 items and a short query it took 22 to 49 ms on an Apple M5 Pro, more than a 16 ms frame; phones are likely slower (not measured). Up to 10,000 items it stayed under 3 ms. For big lists, wait until the user pauses typing, or keep the index in a long-lived isolate. Build it inside that isolate: an index that has searched with Rust cannot be sent to another one.

### Force the Dart backend

```dart
final index = FuzzyIndex<String>(config: const FuzzyConfig(preferNative: false));
```

### Persian and other scripts

```dart
fuzzyMatchIndices('سد', 'سلام دنیا'); // [0, 5]
```

The zero width non-joiner counts as a character, and does not start a new word.

## Options

| `FuzzyConfig` | Default | Meaning |
| --- | --- | --- |
| `caseSensitive` | `false` | Whether `a` differs from `A` |
| `minScore` | `0` | Leave out weaker matches |
| `preferNative` | `true` | Use Rust when it is there |

`search(query, limit:, minScore:)` orders by score, then shorter text, then text, then the order added. An empty query matches everything. `add` takes a `text:` to search instead of `textOf`. `remove` removes the first added entry with an equal item, and looks through the list one by one.

## The Rust library

You do not need Rust. When your app is built, a build hook tries `cargo`. If Rust, the target or the linker is missing, or the build fails, you see a warning that starts with `WARNING: fuzzy_search`, the app builds, and the package uses Dart. `index.activeBackend` says which one runs: `'rust_ffi'` or `'dart'`.

To use Rust, install it from [rustup.rs](https://rustup.rs). For phones, add the targets too, for example `rustup target add aarch64-linux-android aarch64-apple-ios`. The hook does not use the network. The web always uses Dart.

## Speed

Rust is about 1.2 to 2.4 times as fast as Dart in this table. `search` with `limit: 20`, names of about 22 characters, Dart 3.12.2, compiled ahead of time, Apple M5 Pro, median times:

| Items | Query | Matches | Rust | Dart |
| ---: | --- | ---: | ---: | ---: |
| 1,000 | `set` | 310 | 0.06 ms | 0.14 ms |
| 1,000 | `qzx` | 0 | 0.01 ms | 0.02 ms |
| 10,000 | `s` | 6,534 | 1.9 ms | 2.6 ms |
| 10,000 | `set` | 3,130 | 1.1 ms | 2.0 ms |
| 10,000 | `qzx` | 0 | 0.14 ms | 0.23 ms |
| 100,000 | `s` | 65,506 | 40 ms | 49 ms |
| 100,000 | `set` | 31,560 | 22 ms | 37 ms |
| 100,000 | `qzx` | 0 | 1.7 ms | 2.7 ms |

Adding 100,000 items took about 50 ms, and the first Rust search after a change about 4 ms more. Run [the benchmark](https://github.com/alisinaee/fuzzy_search/blob/main/benchmark/search_benchmark.dart) on your own machine.

## Troubleshooting

| Problem | Reason |
| --- | --- |
| `activeBackend` is `'dart'` | Read the `WARNING: fuzzy_search` line of the build, or `.dart_tool/hooks_runner/fuzzy_search/*/stderr.txt` |
| Still `'dart'` after you installed a Rust target | The hook result is cached. Run `flutter clean`, or delete `.dart_tool/hooks_runner` |
| `'dart compile' does not support build hooks` | Dart limits this. Use `dart build cli` |
| `object is unsendable` with isolates | Build the index inside the isolate that searches it |

## What is tested

- Rust and Dart give the same results on seeded random texts: accents, Persian, Arabic, CJK, emoji, combining marks, `\0` and long texts.
- A Dart app built without cargo and with a failing cargo, from a read-only copy of the package.
- On macOS: Rust in a Dart app (run) and in a Flutter app (built).
- Flutter builds for Android (APK) and iOS (device, not signed) succeed without the Rust targets. The apps were not run.

Not tested yet: any phone, the Rust library on Android or iOS, and Linux or Windows outside CI.

## Contributing and license

Issues and pull requests are welcome: see [CONTRIBUTING.md](https://github.com/alisinaee/fuzzy_search/blob/main/CONTRIBUTING.md). MIT license.
