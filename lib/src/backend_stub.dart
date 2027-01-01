import 'dart:typed_data';

/// There is no Rust library without `dart:ffi`, for example on the web.
const bool isNativeBackendAvailable = false;

/// Never created, because [isNativeBackendAvailable] is false.
final class NativeTexts {
  /// Not supported here.
  NativeTexts(List<Int32List> texts) {
    throw UnsupportedError('No native backend on this platform');
  }

  /// Not supported here.
  Int32List scores(Int32List query) => throw UnsupportedError('No native backend');

  /// Not supported here.
  Int32List indices(Int32List query, List<int> ids) => throw UnsupportedError('No native backend');

  /// Does nothing.
  void dispose() {}
}
