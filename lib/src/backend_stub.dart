import 'scorer_dart.dart';

/// Whether the Rust FFI native backend is available on this platform.
bool get isNativeBackendAvailable => false;

/// Name of the active backend given [preferNative].
String activeBackendName({bool preferNative = true}) => 'dart';

/// Computes a fuzzy match score via the pure-Dart backend.
int backendScore(
  String query,
  String text, {
  bool caseSensitive = false,
  bool preferNative = true,
}) {
  return dartFuzzyScore(query, text, caseSensitive: caseSensitive);
}

/// Computes matched Unicode scalar indices via the pure-Dart backend.
List<int>? backendMatchIndices(
  String query,
  String text, {
  bool caseSensitive = false,
  bool preferNative = true,
}) {
  return dartFuzzyMatchIndices(query, text, caseSensitive: caseSensitive);
}
