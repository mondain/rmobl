import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'codec2.dart';
import 'native_status.dart';
import 'opus.dart';
import 'native_library.dart';

Future<NativeStatus?> check() async {
  if (!hasNativeLibraries) return null;
  return (
    reticulum: _passes(_checkReticulum),
    opus: _passes(_checkOpus),
    // Not built for iOS.
    codec2: Platform.isAndroid ? _passes(_checkCodec2) : null,
  );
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
  final library = openNativeLibrary('librmobl_reticulum.so');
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

/// Encodes one frame of silence and decodes it again.
bool _checkCodec2() {
  Codec2? codec;
  try {
    codec = Codec2(3200);
    final coded = codec.encode(Int16List(codec.samples));
    return codec.decode(coded).length == codec.samples;
  } on StateError {
    return false;
  } finally {
    codec?.close();
  }
}
