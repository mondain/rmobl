import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'native_library.dart';

// Dart bindings for native/opus_codec.h. Only import this where dart:ffi and
// the packaged libraries are available.

const opusSampleRate = 16000;
const opusFrameSamples = 320;
const _maxDecodeSamples = 1920;
const _packetCapacity = 256;

/// Values mirror rmobl_opus_profile.
enum OpusProfile { wideband, narrowband, radio8k, radio6k }

class OpusException implements Exception {
  const OpusException(this.message);

  final String message;

  @override
  String toString() => 'OpusException: $message';
}

typedef _Codec = Pointer<Void>;
typedef _FreeNative = Void Function(_Codec);
typedef _Free = void Function(_Codec);

final class _OpusLibrary {
  _OpusLibrary(DynamicLibrary library)
    : createEncoder = library
          .lookupFunction<_Codec Function(Int32), _Codec Function(int)>(
            'rmobl_opus_encoder_create',
          ),
      createDecoder = library
          .lookupFunction<_Codec Function(), _Codec Function()>(
            'rmobl_opus_decoder_create',
          ),
      freeEncoder = library.lookupFunction<_FreeNative, _Free>(
        'rmobl_opus_encoder_free',
      ),
      freeDecoder = library.lookupFunction<_FreeNative, _Free>(
        'rmobl_opus_decoder_free',
      ),
      encoderFinalizer = NativeFinalizer(
        library
            .lookup<NativeFunction<_FreeNative>>('rmobl_opus_encoder_free')
            .cast(),
      ),
      decoderFinalizer = NativeFinalizer(
        library
            .lookup<NativeFunction<_FreeNative>>('rmobl_opus_decoder_free')
            .cast(),
      ),
      encode = library
          .lookupFunction<
            Int Function(_Codec, Pointer<Int16>, Size, Pointer<Uint8>, Size),
            int Function(_Codec, Pointer<Int16>, int, Pointer<Uint8>, int)
          >('rmobl_opus_encode'),
      decode = library
          .lookupFunction<
            Int Function(_Codec, Pointer<Uint8>, Size, Pointer<Int16>, Size),
            int Function(_Codec, Pointer<Uint8>, int, Pointer<Int16>, int)
          >('rmobl_opus_decode');

  static final instance = _OpusLibrary(openNativeLibrary('librmobl_opus.so'));

  final _Codec Function(int) createEncoder;
  final _Codec Function() createDecoder;
  final _Free freeEncoder;
  final _Free freeDecoder;
  final NativeFinalizer encoderFinalizer;
  final NativeFinalizer decoderFinalizer;
  final int Function(_Codec, Pointer<Int16>, int, Pointer<Uint8>, int) encode;
  final int Function(_Codec, Pointer<Uint8>, int, Pointer<Int16>, int) decode;
}

/// Encodes mono 16 kHz PCM in 20 ms frames. Use one per media direction.
final class OpusEncoder implements Finalizable {
  OpusEncoder([OpusProfile profile = OpusProfile.wideband])
    : _library = _OpusLibrary.instance {
    _handle = _library.createEncoder(profile.index);
    if (_handle == nullptr) {
      throw const OpusException('could not create an encoder');
    }
    _library.encoderFinalizer.attach(this, _handle, detach: this);
  }

  final _OpusLibrary _library;
  late _Codec _handle;

  /// Returns the raw Opus packet for exactly [opusFrameSamples] samples.
  Uint8List encode(Int16List pcm) {
    if (_handle == nullptr) throw StateError('The encoder is closed');
    if (pcm.length != opusFrameSamples) {
      throw ArgumentError.value(pcm.length, 'pcm', 'needs one 20 ms frame');
    }
    return using((arena) {
      final input = arena<Int16>(opusFrameSamples);
      input.asTypedList(opusFrameSamples).setAll(0, pcm);
      final output = arena<Uint8>(_packetCapacity);
      final bytes = _library.encode(
        _handle,
        input,
        opusFrameSamples,
        output,
        _packetCapacity,
      );
      if (bytes < 0) throw OpusException('encode failed with $bytes');
      return Uint8List.fromList(output.asTypedList(bytes));
    });
  }

  void close() {
    if (_handle == nullptr) return;
    _library.encoderFinalizer.detach(this);
    _library.freeEncoder(_handle);
    _handle = nullptr;
  }
}

/// Decodes raw Opus packets to mono 16 kHz PCM. Use one per media direction.
final class OpusDecoder implements Finalizable {
  OpusDecoder() : _library = _OpusLibrary.instance {
    _handle = _library.createDecoder();
    if (_handle == nullptr) {
      throw const OpusException('could not create a decoder');
    }
    _library.decoderFinalizer.attach(this, _handle, detach: this);
  }

  final _OpusLibrary _library;
  late _Codec _handle;

  /// Decodes one packet. A null [packet] conceals one lost 20 ms frame.
  Int16List decode(Uint8List? packet) {
    if (_handle == nullptr) throw StateError('The decoder is closed');
    if (packet != null && packet.isEmpty) {
      throw ArgumentError.value(packet, 'packet', 'is empty');
    }
    return using((arena) {
      var input = nullptr.cast<Uint8>();
      if (packet != null) {
        input = arena<Uint8>(packet.length);
        input.asTypedList(packet.length).setAll(0, packet);
      }
      final output = arena<Int16>(_maxDecodeSamples);
      final samples = _library.decode(
        _handle,
        input,
        packet?.length ?? 0,
        output,
        _maxDecodeSamples,
      );
      if (samples < 0) throw OpusException('decode failed with $samples');
      return Int16List.fromList(output.asTypedList(samples));
    });
  }

  void close() {
    if (_handle == nullptr) return;
    _library.decoderFinalizer.detach(this);
    _library.freeDecoder(_handle);
    _handle = nullptr;
  }
}
