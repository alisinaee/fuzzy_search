import 'package:native_fuzzy_search/native_fuzzy_search.dart';
import 'package:native_fuzzy_search/src/scorer_dart.dart';
import 'package:test/test.dart';

void main() {
  group('Backend parity (rust_ffi vs dart)', () {
    final cases = <(String query, String text, bool caseSensitive)>[
      ('', '', false),
      ('', 'hello_world', false),
      ('', 'سلام دنیا', true),
      ('abc', 'abc', false),
      ('abc', 'abc', true),
      ('abc', 'ABC', false),
      ('abc', 'ABC', true),
      ('abc', 'abcdef', false),
      ('abc', 'a_b_c', false),
      ('abc', 'xabc', false),
      ('abc', 'axbxc', false),
      ('abcdef', 'abc', false),
      ('xyz', 'hello', false),
      ('fb', 'foo_bar', false),
      ('fb', 'foo-bar', false),
      ('fb', 'foo/bar', false),
      ('fb', 'fooBar', false),
      ('fb', 'foobar', false),
      ('fb', 'af_foo_bar', false),
      ('fb', 'fooBarBaz', true),
      ('fB', 'fooBarBaz', true),
      ('fB', 'foobarbaz', true),
      ('nfs', 'native_fuzzy_search', false),
      ('nfs', 'nativeFuzzySearch', false),
      ('nfs', 'nativefuzzysearch', false),
      ('سد', 'سلام دنیا', false),
      ('سلام', 'سلام دنیا', false),
      ('جف', 'جستجوی فازی', false),
      ('é', 'Café', false),
      ('é', 'CAFÉ', false),
      ('é', 'CAFÉ', true),
      ('É', 'café', false),
      ('É', 'café', true),
      ('ü', 'über_cool', false),
      ('😀b', 'a😀_bar', false),
      ('🔍f', 'hello 🔍 fuzzy', false),
      ('中文', '你好中文世界', false),
      ('ab', 'a${'z' * 200}b', false),
      ('ab' * 50, '${'z' * 100}${'ab' * 50}', false),
    ];

    test('native Rust FFI backend is loaded and active', () {
      final nativeIndex = FuzzyIndex<String>();
      final dartIndex = FuzzyIndex<String>(
        config: const FuzzyConfig(preferNative: false),
      );
      expect(nativeIndex.activeBackend, 'rust_ffi');
      expect(dartIndex.activeBackend, 'dart');
    });

    test('scores and match indices match identically across all cases', () {
      for (final (query, text, caseSensitive) in cases) {
        final rustScore = fuzzyScore(
          query,
          text,
          caseSensitive: caseSensitive,
          preferNative: true,
        );
        final dartScore = fuzzyScore(
          query,
          text,
          caseSensitive: caseSensitive,
          preferNative: false,
        );
        final directDartScore = dartFuzzyScore(
          query,
          text,
          caseSensitive: caseSensitive,
        );

        expect(
          rustScore,
          equals(dartScore),
          reason:
              'Score mismatch for query="$query", text="$text", '
              'caseSensitive=$caseSensitive',
        );
        expect(rustScore, equals(directDartScore));

        final rustIndices = fuzzyMatchIndices(
          query,
          text,
          caseSensitive: caseSensitive,
          preferNative: true,
        );
        final dartIndices = fuzzyMatchIndices(
          query,
          text,
          caseSensitive: caseSensitive,
          preferNative: false,
        );
        final directDartIndices = dartFuzzyMatchIndices(
          query,
          text,
          caseSensitive: caseSensitive,
        );

        expect(
          rustIndices,
          equals(dartIndices),
          reason:
              'Indices mismatch for query="$query", text="$text", '
              'caseSensitive=$caseSensitive',
        );
        expect(rustIndices, equals(directDartIndices));
      }
    });
  });

  group('Scoring semantics', () {
    test('ranks exact > prefix > boundary > offset > scattered', () {
      final exact = fuzzyScore('abc', 'abc');
      final prefix = fuzzyScore('abc', 'abcdef');
      final boundary = fuzzyScore('abc', 'a_b_c');
      final offset = fuzzyScore('abc', 'xabc');
      final scattered = fuzzyScore('abc', 'axbxc');

      expect(exact, greaterThan(prefix));
      expect(prefix, greaterThan(boundary));
      expect(boundary, greaterThan(offset));
      expect(offset, greaterThan(scattered));
    });

    test('prefers word boundary and camelCase over plain interior', () {
      expect(fuzzyMatchIndices('fb', 'foo_bar'), [0, 4]);
      expect(fuzzyMatchIndices('fb', 'fooBar'), [0, 3]);
      expect(fuzzyMatchIndices('fb', 'af_foo_bar'), [3, 7]);
      expect(
        fuzzyScore('fb', 'foo_bar'),
        greaterThan(fuzzyScore('fb', 'fooBar')),
      );
      expect(
        fuzzyScore('fb', 'fooBar'),
        greaterThan(fuzzyScore('fb', 'foobar')),
      );
    });

    test('uses Unicode scalar indices for emoji and Persian text', () {
      expect(fuzzyMatchIndices('سد', 'سلام دنیا'), [0, 5]);
      expect(fuzzyMatchIndices('😀b', 'a😀_bar'), [1, 3]);
      expect(fuzzyMatchIndices('é', 'CAFÉ'), [3]);
      expect(fuzzyMatchIndices('é', 'CAFÉ', caseSensitive: true), isNull);
    });

    test('empty query and non-matching cases', () {
      expect(fuzzyScore('', 'anything'), 0);
      expect(fuzzyMatchIndices('', 'anything'), isEmpty);
      expect(fuzzyScore('zzz', 'hello'), -1);
      expect(fuzzyMatchIndices('zzz', 'hello'), isNull);
    });

    test('very wide gap clamps score to zero', () {
      expect(fuzzyScore('ab', 'a${'z' * 200}b'), 0);
      expect(fuzzyMatchIndices('ab', 'a${'z' * 200}b'), [0, 201]);
    });
  });

  group('FuzzyIndex', () {
    test('add, addAll, remove, clear, length, isEmpty', () {
      final index = FuzzyIndex<String>();
      expect(index.isEmpty, isTrue);
      expect(index.length, 0);

      index.add('alpha');
      index.addAll(['beta', 'gamma']);
      expect(index.length, 3);
      expect(index.isEmpty, isFalse);

      expect(index.remove('beta'), isTrue);
      expect(index.remove('missing'), isFalse);
      expect(index.length, 2);

      index.clear();
      expect(index.length, 0);
      expect(index.isEmpty, isTrue);
    });

    test('ranks results and honors limit and minScore', () {
      final index = FuzzyIndex<String>()
        ..addAll(['foobar', 'fooBar', 'foo_bar', 'fb', 'unrelated']);

      final all = index.search('fb');
      expect(all.map((m) => m.item).toList(), [
        'fb',
        'foo_bar',
        'fooBar',
        'foobar',
      ]);

      final limited = index.search('fb', limit: 2);
      expect(limited.map((m) => m.item).toList(), ['fb', 'foo_bar']);

      expect(index.search('fb', limit: 0), isEmpty);

      final filtered = index.search('fb', minScore: all[1].score);
      expect(filtered.map((m) => m.item).toList(), ['fb', 'foo_bar']);
    });

    test('supports custom textOf extractor', () {
      final index = FuzzyIndex<({int id, String label})>(
        textOf: (item) => item.label,
      );
      index.addAll([
        (id: 1, label: 'UserProfileCard'),
        (id: 2, label: 'user_profile_card'),
        (id: 3, label: 'settings_page'),
      ]);

      final matches = index.search('upc');
      expect(matches.length, 2);
      expect(matches.first.item.id, 2);
      expect(matches.first.indices, [0, 5, 13]);
    });

    test('rust_ffi and dart index searches match identically', () {
      final items = ['foo_bar', 'fooBar', 'foobar', 'سلام دنیا', 'Café'];
      final rustIdx = FuzzyIndex<String>()..addAll(items);
      final dartIdx = FuzzyIndex<String>(
        config: const FuzzyConfig(preferNative: false),
      )..addAll(items);

      for (final q in ['fb', 'سد', 'é', '']) {
        final r = rustIdx.search(q);
        final d = dartIdx.search(q);
        expect(r.length, d.length);
        for (var i = 0; i < r.length; i++) {
          expect(r[i].item, d[i].item);
          expect(r[i].score, d[i].score);
          expect(r[i].indices, d[i].indices);
        }
      }
    });
  });
}
