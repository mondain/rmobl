import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'native_status.dart';

// Signatures and constants mirror native/reticulum_bridge.h and
// native/opus_codec.h.
const _wideband = 0;
const _frameSamples = 320;
const _packetCapacity = 256;

typedef _Codec = Pointer<Void>;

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
  final library = DynamicLibrary.open('librmobl_opus.so');
  final createEncoder = library
      .lookupFunction<_Codec Function(Int32), _Codec Function(int)>(
        'rmobl_opus_encoder_create',
      );
  final freeEncoder = library
      .lookupFunction<Void Function(_Codec), void Function(_Codec)>(
        'rmobl_opus_encoder_free',
      );
  final createDecoder = library
      .lookupFunction<_Codec Function(), _Codec Function()>(
        'rmobl_opus_decoder_create',
      );
  final freeDecoder = library
      .lookupFunction<Void Function(_Codec), void Function(_Codec)>(
        'rmobl_opus_decoder_free',
      );
  final encode = library
      .lookupFunction<
        Int Function(_Codec, Pointer<Int16>, Size, Pointer<Uint8>, Size),
        int Function(_Codec, Pointer<Int16>, int, Pointer<Uint8>, int)
      >('rmobl_opus_encode');
  final decode = library
      .lookupFunction<
        Int Function(_Codec, Pointer<Uint8>, Size, Pointer<Int16>, Size),
        int Function(_Codec, Pointer<Uint8>, int, Pointer<Int16>, int)
      >('rmobl_opus_decode');

  return using((arena) {
    final pcm = arena<Int16>(_frameSamples);
    final packet = arena<Uint8>(_packetCapacity);
    final encoder = createEncoder(_wideband);
    final decoder = createDecoder();
    try {
      if (encoder == nullptr || decoder == nullptr) return false;
      final bytes = encode(
        encoder,
        pcm,
        _frameSamples,
        packet,
        _packetCapacity,
      );
      return bytes > 0 &&
          decode(decoder, packet, bytes, pcm, _frameSamples) == _frameSamples;
    } finally {
      // libopus accepts NULL here.
      freeEncoder(encoder);
      freeDecoder(decoder);
    }
  });
}
