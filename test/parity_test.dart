import 'dart:math';

import 'package:fuzzy_search/fuzzy_search.dart';
import 'package:test/test.dart';

/// Pieces that random texts are built from: the places where two scorers could disagree.
const _pieces = <String>[
  'a', 'b', 'c', 'A', 'B', 'z', 'Z', '0', '9', // ASCII
  ' ', '_', '-', '/', '.', '\t', '\n', ':', '(', ')', // separators
  'é', 'É', 'ü', 'Ü', 'ñ', 'ç', // accents
  'İ', 'ı', 'I', 'i', 'ẞ', 'ß', 'Σ', 'σ', 'ς', 'K', 'ǅ', 'ﬁ', // special case folding
  'ɛ', 'ƛ', 'ɤ', 'Ɤ', 'Ა', 'ა', // letters whose case differs between Unicode versions
  'س', 'د', 'ی', 'ك', 'ک', '‌', // Persian, with the zero width non-joiner
  'م', 'َ', 'ّ', 'ـ', // Arabic marks and tatweel
  '中', '文', '字', 'ア', '한', // CJK
  '😀', '👍🏽', '🇮🇷', '👨‍👩‍👧', // emoji, skin tone, flag, joined family
  '́', '̈', // combining marks
  '\u0000',
];

String _random(Random random, int max) => [
  for (var i = random.nextInt(max + 1); i > 0; i--) _pieces[random.nextInt(_pieces.length)],
].join();

/// A query that often matches: some runes of [text] in order, sometimes with another case.
String _queryFor(Random random, String text) {
  final runes = [
    for (final r in text.runes)
      if (random.nextInt(4) == 0) r,
  ];
  final query = String.fromCharCodes(runes);
  return switch (random.nextInt(4)) {
    0 => query.toUpperCase(),
    1 => query.toLowerCase(),
    _ => query,
  };
}

List<Object> _results(FuzzyIndex<int> index, String query, {int? limit}) => [
  for (final m in index.search(query, limit: limit)) (m.item, m.score, m.indices.join(',')),
];

void _expectSame(List<String> texts, List<String> queries, {required bool caseSensitive}) {
  FuzzyIndex<int> index({required bool preferNative}) => FuzzyIndex<int>(
    config: FuzzyConfig(caseSensitive: caseSensitive, preferNative: preferNative),
    textOf: (i) => texts[i],
  )..addAll(List.generate(texts.length, (i) => i));

  final rust = index(preferNative: true);
  final dart = index(preferNative: false);
  expect(rust.activeBackend, 'rust_ffi');
  for (final query in queries) {
    final reason = 'query ${query.runes.toList()}, caseSensitive $caseSensitive';
    expect(_results(rust, query), _results(dart, query), reason: reason);
    expect(_results(rust, query, limit: 3), _results(dart, query, limit: 3), reason: reason);
  }
}

void main() {
  for (final caseSensitive in [false, true]) {
    test('Rust and Dart agree on random texts, caseSensitive $caseSensitive', () {
      final random = Random(20270101);
      for (var round = 0; round < 300; round++) {
        final texts = [for (var i = 0; i < 20; i++) _random(random, 24)];
        final queries = [
          '',
          _random(random, 3),
          _random(random, 40),
          for (var i = 0; i < 6; i++) _queryFor(random, texts[random.nextInt(texts.length)]),
        ];
        _expectSame(texts, queries, caseSensitive: caseSensitive);
      }
    });

    test('Rust and Dart agree on long texts, caseSensitive $caseSensitive', () {
      // More than 16384 cells uses the greedy path.
      final random = Random(7);
      for (var round = 0; round < 20; round++) {
        final texts = [for (var i = 0; i < 4; i++) _random(random, 6000)];
        final queries = [for (final t in texts) _queryFor(random, t.substring(0, t.length ~/ 40))];
        _expectSame(texts, queries, caseSensitive: caseSensitive);
      }
    });
  }

  test('Rust and Dart agree for letters newer than some Unicode tables', () {
    const letters = ['ß', 'ƛ', 'ɛ', 'ɜ', 'ʇ', 'İ', 'ẞ', 'ς'];
    _expectSame(
      [
        for (final c in letters) ...['a$c', '${c}A', c],
      ],
      [
        'A',
        for (final c in letters) ...[c, c.toUpperCase()],
      ],
      caseSensitive: false,
    );
  });

  test('a lone surrogate matches only itself, in both backends', () {
    final high = String.fromCharCode(0xD800);
    final other = String.fromCharCode(0xD801);
    for (final preferNative in [true, false]) {
      final index = FuzzyIndex<String>(config: FuzzyConfig(preferNative: preferNative))
        ..addAll([other, '\uFFFD', 'a$high']);
      expect(index.search(high).map((m) => (m.item, m.indices.single)), [('a$high', 1)]);
    }
  });
}
