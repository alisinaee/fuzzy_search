import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'scorer_dart.dart';

const String _assetId = 'package:native_fuzzy_search/src/backend_ffi.dart';

@Native<Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size, Int32)>(
  assetId: _assetId,
  symbol: 'nfs_score',
)
external int _nfsScore(
  Pointer<Uint8> query,
  int queryLen,
  Pointer<Uint8> text,
  int textLen,
  int caseSensitive,
);

@Native<
  Int32 Function(
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Int32,
    Pointer<Int32>,
    Size,
  )
>(assetId: _assetId, symbol: 'nfs_match_indices')
external int _nfsMatchIndices(
  Pointer<Uint8> query,
  int queryLen,
  Pointer<Uint8> text,
  int textLen,
  int caseSensitive,
  Pointer<Int32> outIndices,
  int outCap,
);

bool? _nativeAvailableCache;

/// Whether the Rust FFI native backend is loaded and callable.
bool get isNativeBackendAvailable {
  final cached = _nativeAvailableCache;
  if (cached != null) {
    return cached;
  }
  try {
    final probe = _nfsScore(nullptr, 0, nullptr, 0, 0);
    _nativeAvailableCache = probe == 0;
  } on Object {
    _nativeAvailableCache = false;
  }
  return _nativeAvailableCache!;
}

/// Name of the active backend given [preferNative].
String activeBackendName({bool preferNative = true}) {
  if (preferNative && isNativeBackendAvailable) {
    return 'rust_ffi';
  }
  return 'dart';
}

/// Computes a fuzzy match score via Rust FFI when available, falling back to
/// pure Dart.
int backendScore(
  String query,
  String text, {
  bool caseSensitive = false,
  bool preferNative = true,
}) {
  if (!preferNative || !isNativeBackendAvailable) {
    return dartFuzzyScore(query, text, caseSensitive: caseSensitive);
  }
  if (query.isEmpty) {
    return 0;
  }
  final queryBytes = utf8.encode(query);
  final textBytes = utf8.encode(text);
  final qPtr = queryBytes.isEmpty ? nullptr : malloc<Uint8>(queryBytes.length);
  final tPtr = textBytes.isEmpty ? nullptr : malloc<Uint8>(textBytes.length);
  try {
    if (queryBytes.isNotEmpty) {
      qPtr.asTypedList(queryBytes.length).setAll(0, queryBytes);
    }
    if (textBytes.isNotEmpty) {
      tPtr.asTypedList(textBytes.length).setAll(0, textBytes);
    }
    return _nfsScore(
      qPtr,
      queryBytes.length,
      tPtr,
      textBytes.length,
      caseSensitive ? 1 : 0,
    );
  } finally {
    if (qPtr != nullptr) {
      malloc.free(qPtr);
    }
    if (tPtr != nullptr) {
      malloc.free(tPtr);
    }
  }
}

/// Computes matched Unicode scalar indices via Rust FFI when available,
/// falling back to pure Dart.
List<int>? backendMatchIndices(
  String query,
  String text, {
  bool caseSensitive = false,
  bool preferNative = true,
}) {
  if (!preferNative || !isNativeBackendAvailable) {
    return dartFuzzyMatchIndices(query, text, caseSensitive: caseSensitive);
  }
  if (query.isEmpty) {
    return const <int>[];
  }
  final queryBytes = utf8.encode(query);
  final textBytes = utf8.encode(text);
  final cap = query.runes.length;
  final qPtr = queryBytes.isEmpty ? nullptr : malloc<Uint8>(queryBytes.length);
  final tPtr = textBytes.isEmpty ? nullptr : malloc<Uint8>(textBytes.length);
  final outPtr = cap == 0 ? nullptr : malloc<Int32>(cap);
  try {
    if (queryBytes.isNotEmpty) {
      qPtr.asTypedList(queryBytes.length).setAll(0, queryBytes);
    }
    if (textBytes.isNotEmpty) {
      tPtr.asTypedList(textBytes.length).setAll(0, textBytes);
    }
    final count = _nfsMatchIndices(
      qPtr,
      queryBytes.length,
      tPtr,
      textBytes.length,
      caseSensitive ? 1 : 0,
      outPtr,
      cap,
    );
    if (count < 0) {
      return null;
    }
    final view = outPtr.asTypedList(count);
    return List<int>.generate(count, (i) => view[i], growable: false);
  } finally {
    if (qPtr != nullptr) {
      malloc.free(qPtr);
    }
    if (tPtr != nullptr) {
      malloc.free(tPtr);
    }
    if (outPtr != nullptr) {
      malloc.free(outPtr);
    }
  }
}
