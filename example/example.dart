import 'package:fuzzy_search/fuzzy_search.dart';

void main() {
  final index = FuzzyIndex<String>()
    ..addAll([
      'fuzzy_search',
      'fuzzySearch',
      'fuzzysearch',
      'fuzzy_index_builder',
      'hello_world',
      'سلام دنیا',
    ]);

  print('Active backend: ${index.activeBackend}');

  final results = index.search('fs', limit: 3);
  for (final match in results) {
    print('${match.text}: score=${match.score}, indices=${match.indices}');
  }

  final persianScore = fuzzyScore('سد', 'سلام دنیا');
  final persianIndices = fuzzyMatchIndices('سد', 'سلام دنیا');
  print(
    'Persian "سد" in "سلام دنیا": score=$persianScore, indices=$persianIndices',
  );
}
