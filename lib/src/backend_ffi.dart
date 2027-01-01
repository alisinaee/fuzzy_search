import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

const String _assetId = 'package:fuzzy_search/src/backend_ffi.dart';
const int _abiVersion = 2;

@Native<Int32 Function()>(assetId: _assetId, symbol: 'nfs_abi')
external int _nfsAbi();

@Native<Void Function(Pointer<Int32>, Pointer<Int32>, Size, Pointer<Int32>, Size, Pointer<Int32>)>(
  assetId: _assetId,
  symbol: 'nfs_scores',
)
external void _nfsScores(
  Pointer<Int32> data,
  Pointer<Int32> offsets,
  int count,
  Pointer<Int32> query,
  int m,
  Pointer<Int32> outScores,
);

@Native<
  Void Function(
    Pointer<Int32>,
    Pointer<Int32>,
    Size,
    Pointer<Int32>,
    Size,
    Pointer<Int32>,
    Size,
    Pointer<Int32>,
  )
>(assetId: _assetId, symbol: 'nfs_indices')
external void _nfsIndices(
  Pointer<Int32> data,
  Pointer<Int32> offsets,
  int count,
  Pointer<Int32> query,
  int m,
  Pointer<Int32> ids,
  int k,
  Pointer<Int32> outIndices,
);

/// Whether the Rust library is there. Checked once per isolate, on first use.
final bool isNativeBackendAvailable = _probe();

bool _probe() {
  try {
    return _nfsAbi() == _abiVersion;
  } on Object {
    // No library was built for this platform.
    return false;
  }
}

final NativeFinalizer _finalizer = NativeFinalizer(malloc.nativeFree);

/// A copy of prepared texts in native memory, searched with one call for all of them.
///
/// The memory is freed by [dispose], or by the garbage collector when this object is dropped.
final class NativeTexts implements Finalizable {
  /// Copies [texts], as made by `prepareText`.
  factory NativeTexts(List<Int32List> texts) {
    var total = 0;
    for (final text in texts) {
      total += text.length;
    }
    // One block: the offsets (count + 1 integers), then the data of all texts.
    final length = texts.length + 1 + total;
    final block = malloc<Int32>(length);
    final offsets = block.asTypedList(texts.length + 1);
    final data = (block + texts.length + 1).asTypedList(total);
    var at = 0;
    for (var i = 0; i < texts.length; i++) {
      offsets[i] = at ~/ 3;
      data.setAll(at, texts[i]);
      at += texts[i].length;
    }
    offsets[texts.length] = at ~/ 3;
    final result = NativeTexts._(block, texts.length);
    _finalizer.attach(result, block.cast(), detach: result, externalSize: length * 4);
    return result;
  }

  NativeTexts._(this._block, this._count);

  final Pointer<Int32> _block;
  final int _count;
  bool _disposed = false;

  Pointer<Int32> get _data => _block + _count + 1;

  /// The score of every text for a prepared [query], `-1` where it does not match.
  Int32List scores(Int32List query) {
    assert(!_disposed);
    final m = query.length ~/ 2;
    final scratch = malloc<Int32>(query.length + _count);
    try {
      scratch.asTypedList(query.length).setAll(0, query);
      final out = scratch + query.length;
      _nfsScores(_data, _block, _count, scratch, m, out);
      return Int32List.fromList(out.asTypedList(_count));
    } finally {
      malloc.free(scratch);
    }
  }

  /// The matched positions of the texts named by [ids], which must all match [query]:
  /// `m` integers for each id.
  Int32List indices(Int32List query, List<int> ids) {
    assert(!_disposed);
    final m = query.length ~/ 2;
    final out = ids.length * m;
    final scratch = malloc<Int32>(query.length + ids.length + out);
    try {
      scratch.asTypedList(query.length).setAll(0, query);
      final idPointer = scratch + query.length;
      idPointer.asTypedList(ids.length).setAll(0, ids);
      final outPointer = idPointer + ids.length;
      _nfsIndices(_data, _block, _count, scratch, m, idPointer, ids.length, outPointer);
      return Int32List.fromList(outPointer.asTypedList(out));
    } finally {
      malloc.free(scratch);
    }
  }

  /// Frees the native memory now.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _finalizer.detach(this);
    malloc.free(_block);
  }
}
