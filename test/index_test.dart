import 'dart:isolate';

import 'package:fuzzy_search/fuzzy_search.dart';
import 'package:test/test.dart';

void main() {
  test('equal texts come back in the order they were added', () {
    for (final preferNative in [true, false]) {
      final index = FuzzyIndex<int>(
        config: FuzzyConfig(preferNative: preferNative),
        textOf: (_) => 'same',
      )..addAll(List.generate(60, (i) => i));
      expect(index.search('s', limit: 5).map((m) => m.item), [0, 1, 2, 3, 4]);
    }
  });

  test('remove takes the first added of two equal items', () {
    final index = FuzzyIndex<String>()
      ..add('a', text: 'first')
      ..add('a', text: 'second');
    expect(index.remove('a'), isTrue);
    expect(index.search('').single.text, 'second');
  });

  test('changes after a search are seen by the next search', () {
    final index = FuzzyIndex<String>()..add('apple');
    expect(index.search('a'), hasLength(1));
    index.add('avocado');
    expect(index.search('a'), hasLength(2));
    index.remove('apple');
    expect(index.search('a').single.item, 'avocado');
    index.clear();
    expect(index.search('a'), isEmpty);
    index.add('again');
    expect(index.search('a').single.item, 'again');
  });

  test('an index can be built and searched in another isolate', () async {
    final found = await Isolate.run(
      () => (FuzzyIndex<String>()..addAll(['alpha', 'beta'])).search('bt').single.text,
    );
    expect(found, 'beta');
  });

  group('matchRanges', () {
    List<String> parts(String text, String query) => [
      for (final r in matchRanges(text, fuzzyMatchIndices(query, text)!))
        text.substring(r.start, r.end),
    ];

    test('gives String offsets after emoji', () {
      expect(parts('😀👍🏽 abc', 'ac'), ['a', 'c']);
    });

    test('joins neighbours, including two code unit characters', () {
      expect(parts('x😀😀y', '😀😀y'), ['😀😀y']);
    });

    test('empty indices give no ranges', () {
      expect(matchRanges('abc', const []), isEmpty);
    });

    test('is on each match', () {
      final match = (FuzzyIndex<String>()..add('🇮🇷 Tehran')).search('teh').single;
      expect(match.indices, [3, 4, 5]);
      expect(match.ranges, [(start: 5, end: 8)]);
    });
  });
}
