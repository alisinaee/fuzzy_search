// Rust against Dart. A build hook needs `dart build`, not `dart compile exe`:
//   dart build cli -t benchmark/search_benchmark.dart -o build/benchmark
//   build/benchmark/bundle/bin/search_benchmark
// ignore_for_file: avoid_print
import 'dart:math';

import 'package:fuzzy_search/fuzzy_search.dart';

const _words = [
  'user',
  'profile',
  'settings',
  'page',
  'search',
  'index',
  'order',
  'invoice',
  'payment',
  'widget',
  'button',
  'list',
  'detail',
  'service',
  'model',
  'view',
  'main',
  'config',
  'test',
  'data',
];

/// Names such as `order_list_view 417`, about 22 characters long.
List<String> _items(int count) {
  final random = Random(1);
  String word() => _words[random.nextInt(_words.length)];
  return [for (var i = 0; i < count; i++) '${word()}_${word()}_${word()} ${random.nextInt(999)}'];
}

/// The median time of [body] in milliseconds.
double _time(void Function() body) {
  final times = <int>[];
  final total = Stopwatch()..start();
  while (times.length < 15 || (total.elapsedMilliseconds < 500 && times.length < 2000)) {
    final watch = Stopwatch()..start();
    body();
    times.add(watch.elapsedMicroseconds);
  }
  times.sort();
  return times[times.length ~/ 2] / 1000;
}

String _ms(double value) => value < 10 ? value.toStringAsFixed(3) : value.toStringAsFixed(1);

void main() {
  print('| Items | Query | Matches | Rust | Dart |');
  print('| ---: | --- | ---: | ---: | ---: |');
  for (final count in [10, 100, 1000, 10000, 100000]) {
    final items = _items(count);
    final rust = FuzzyIndex<String>()..addAll(items);
    final dart = FuzzyIndex<String>(config: const FuzzyConfig(preferNative: false))..addAll(items);
    if (rust.activeBackend != 'rust_ffi') {
      throw StateError('The Rust library was not built');
    }
    for (final query in ['s', 'set', 'userpage', 'qzx']) {
      final matches = rust.search(query).length;
      print(
        '| $count | `$query` | $matches | ${_ms(_time(() => rust.search(query, limit: 20)))} '
        '| ${_ms(_time(() => dart.search(query, limit: 20)))} |',
      );
    }
  }
  for (final count in [1000, 10000, 100000]) {
    final items = _items(count);
    final add = _time(() => FuzzyIndex<String>().addAll(items));
    // The first search with Rust also copies the texts to native memory.
    final index = FuzzyIndex<String>()..addAll(items);
    final first = _time(() {
      index
        ..add('one more')
        ..remove('one more')
        ..search('qzx');
    });
    final next = _time(() => index.search('qzx'));
    print('$count items: addAll ${_ms(add)} ms, copy after a change ${_ms(first - next)} ms');
  }
}
