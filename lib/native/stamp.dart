import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'native_library.dart';

// Network stamps, as in native/node_bridge.h. Only import this where dart:ffi
// and the packaged libraries are available.

const stampMaterialSize = 90;
const stampSize = 14;
const _stampCost = 25.0;

/// Searches for a stamp over [material] on an isolate of its own, since it
/// takes seconds.
Future<Uint8List> findStamp(Uint8List material) =>
    Isolate.run(() => _find(material));

Uint8List _find(Uint8List material) => using((arena) {
  final find = openNativeLibrary('librmobl_reticulum.so')
      .lookupFunction<
        Int Function(Pointer<Uint8>, Double, Uint32, Pointer<Uint8>),
        int Function(Pointer<Uint8>, double, int, Pointer<Uint8>)
      >('rmobl_stamp_find');
  final input = arena<Uint8>(stampMaterialSize);
  input.asTypedList(stampMaterialSize).setAll(0, material);
  final output = arena<Uint8>(stampSize);
  if (find(input, _stampCost, 0, output) != 1) {
    throw StateError('No stamp was found');
  }
  return Uint8List.fromList(output.asTypedList(stampSize));
});
