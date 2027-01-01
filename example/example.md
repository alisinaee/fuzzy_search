# Examples

> **More Flutter & Dart packages:** [alisinaee.github.io/packages](https://alisinaee.github.io/packages/) · [README](https://github.com/alisinaee/fuzzy_search#readme)

[example.dart](https://github.com/alisinaee/fuzzy_search/blob/main/example/example.dart) is a small command line program.

## Highlight matches in Flutter

```dart
import 'package:flutter/material.dart';
import 'package:fuzzy_search/fuzzy_search.dart';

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
