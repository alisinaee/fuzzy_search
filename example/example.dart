// ignore_for_file: avoid_print
import 'package:fuzzy_search/fuzzy_search.dart';

void main() {
  final index = FuzzyIndex<String>()
    ..addAll(['user_settings_page', 'userProfile', 'hello_world', 'سلام دنیا']);

  print('Backend: ${index.activeBackend}');
  for (final query in ['usp', 'سد']) {
    for (final match in index.search(query, limit: 3)) {
      final parts = [for (final r in match.ranges) match.text.substring(r.start, r.end)];
      print('$query -> ${match.text}  score ${match.score}  matched $parts');
    }
  }
}
