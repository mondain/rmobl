import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'native_status.dart';
import 'opus.dart';

Future<NativeStatus?> check() async {
  if (!Platform.isAndroid) return null;
  return (reticulum: _passes(_checkReticulum), opus: _passes(_checkOpus));
}

bool _passes(bool Function() selfCheck) {
  try {
    return selfCheck();
  } on ArgumentError {
    // dart:ffi reports a missing library or symbol as an ArgumentError.
    return false;
  }
}

bool _checkReticulum() {
  final library = DynamicLibrary.open('librmobl_reticulum.so');
  final probe = library.lookupFunction<Int Function(), int Function()>(
    'rmobl_reticulum_probe',
  );
  return probe() == 1;
}

/// Encodes one 20 ms frame of silence and decodes it again.
bool _checkOpus() {
  OpusEncoder? encoder;
  OpusDecoder? decoder;
  try {
    encoder = OpusEncoder();
    decoder = OpusDecoder();
    final packet = encoder.encode(Int16List(opusFrameSamples));
    return decoder.decode(packet).length == opusFrameSamples;
  } on OpusException {
    return false;
  } finally {
    encoder?.close();
    decoder?.close();
  }
}
