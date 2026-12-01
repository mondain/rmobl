import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../audio/radio_codec.dart';
import 'native_library.dart';

// Dart bindings for native/codec2_codec.h. Only import this where dart:ffi and
// the packaged library are available: not on iOS yet.

typedef _Codec = Pointer<Void>;
typedef _FreeNative = Void Function(_Codec);
typedef _Free = void Function(_Codec);

final class _Codec2Library {
  _Codec2Library(DynamicLibrary library)
    : create = library
          .lookupFunction<_Codec Function(Int), _Codec Function(int)>(
            'rmobl_codec2_create',
          ),
      free = library.lookupFunction<_FreeNative, _Free>('rmobl_codec2_free'),
      finalizer = NativeFinalizer(
        library.lookup<NativeFunction<_FreeNative>>('rmobl_codec2_free').cast(),
      ),
      samples = library
          .lookupFunction<Size Function(_Codec), int Function(_Codec)>(
            'rmobl_codec2_samples',
          ),
      bytes = library
          .lookupFunction<Size Function(_Codec), int Function(_Codec)>(
            'rmobl_codec2_bytes',
          ),
      encode = library
          .lookupFunction<
            Int Function(_Codec, Pointer<Int16>, Size, Pointer<Uint8>, Size),
            int Function(_Codec, Pointer<Int16>, int, Pointer<Uint8>, int)
          >('rmobl_codec2_encode'),
      decode = library
          .lookupFunction<
            Int Function(_Codec, Pointer<Uint8>, Size, Pointer<Int16>, Size),
            int Function(_Codec, Pointer<Uint8>, int, Pointer<Int16>, int)
          >('rmobl_codec2_decode');

  static final instance = _Codec2Library(
    openNativeLibrary('librmobl_codec2.so'),
  );

  final _Codec Function(int) create;
  final _Free free;
  final NativeFinalizer finalizer;
  final int Function(_Codec) samples, bytes;
  final int Function(_Codec, Pointer<Int16>, int, Pointer<Uint8>, int) encode;
  final int Function(_Codec, Pointer<Uint8>, int, Pointer<Int16>, int) decode;
}

/// A Codec2 coder for one direction, in the mode named by its bit rate.
final class Codec2 implements Codec2Frames, Finalizable {
  Codec2(int mode) : _library = _Codec2Library.instance {
    _handle = _library.create(mode);
    if (_handle == nullptr) {
      throw StateError('Could not create Codec2 $mode');
    }
    _library.finalizer.attach(this, _handle, detach: this);
    samples = _library.samples(_handle);
    _bytes = _library.bytes(_handle);
  }

  final _Codec2Library _library;
  late _Codec _handle;
  late final int _bytes;

  @override
  late final int samples;

  @override
  Uint8List encode(Int16List pcm) {
    if (_handle == nullptr) throw StateError('The codec is closed');
    return using((arena) {
      final input = arena<Int16>(samples);
      input.asTypedList(samples).setAll(0, pcm);
      final output = arena<Uint8>(_bytes);
      final written = _library.encode(
        _handle,
        input,
        pcm.length,
        output,
        _bytes,
      );
      if (written < 0) throw StateError('Codec2 could not encode');
      return Uint8List.fromList(output.asTypedList(written));
    });
  }

  @override
  Int16List decode(Uint8List bytes) {
    if (_handle == nullptr) throw StateError('The codec is closed');
    return using((arena) {
      final input = arena<Uint8>(bytes.length);
      input.asTypedList(bytes.length).setAll(0, bytes);
      final output = arena<Int16>(samples);
      final written = _library.decode(
        _handle,
        input,
        bytes.length,
        output,
        samples,
      );
      if (written < 0) throw StateError('Codec2 could not decode');
      return Int16List.fromList(output.asTypedList(written));
    });
  }

  @override
  void close() {
    if (_handle == nullptr) return;
    _library.finalizer.detach(this);
    _library.free(_handle);
    _handle = nullptr;
  }
}
