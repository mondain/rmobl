import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../network/packet_transport.dart';
import 'native_library.dart';

// Dart bindings for native/hdlc_bridge.h. Only import this where dart:ffi and
// the packaged libraries are available.

const hdlcPacketCapacity = 4160;
const _encodedCapacity = 2 * hdlcPacketCapacity + 2;

typedef _Decoder = Pointer<Void>;
typedef _FreeNative = Void Function(_Decoder);
typedef _Free = void Function(_Decoder);
typedef _Frame = int Function(Pointer<Uint8>, int, Pointer<Uint8>, int);
typedef _Read = int Function(
  _Decoder,
  Pointer<Uint8>,
  int,
  Pointer<Size>,
  Pointer<Uint8>,
  int,
);

final class _HdlcLibrary {
  _HdlcLibrary(DynamicLibrary library)
    : create = library.lookupFunction<_Decoder Function(), _Decoder Function()>(
        'rmobl_hdlc_decoder_create',
      ),
      free = library.lookupFunction<_FreeNative, _Free>(
        'rmobl_hdlc_decoder_free',
      ),
      finalizer = NativeFinalizer(
        library
            .lookup<NativeFunction<_FreeNative>>('rmobl_hdlc_decoder_free')
            .cast(),
      ),
      frame = library
          .lookupFunction<
            Size Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size),
            _Frame
          >('rmobl_hdlc_frame'),
      read = library
          .lookupFunction<
            Size Function(
              _Decoder,
              Pointer<Uint8>,
              Size,
              Pointer<Size>,
              Pointer<Uint8>,
              Size,
            ),
            _Read
          >('rmobl_hdlc_read');

  static final instance = _HdlcLibrary(
    openNativeLibrary('librmobl_reticulum.so'),
  );

  final _Decoder Function() create;
  final _Free free;
  final NativeFinalizer finalizer;
  final _Frame frame;
  final _Read read;
}

/// Reticulum's HDLC framing, from Reticulum-C.
final class HdlcFraming implements StreamFraming, Finalizable {
  HdlcFraming() : _library = _HdlcLibrary.instance {
    _decoder = _library.create();
    if (_decoder == nullptr) throw StateError('Could not create a decoder');
    _library.finalizer.attach(this, _decoder, detach: this);
  }

  final _HdlcLibrary _library;
  late _Decoder _decoder;

  @override
  Uint8List frame(Uint8List packet) {
    if (packet.isEmpty || packet.length > hdlcPacketCapacity) {
      throw ArgumentError.value(packet.length, 'packet', 'cannot be framed');
    }
    return using((arena) {
      final input = arena<Uint8>(packet.length);
      input.asTypedList(packet.length).setAll(0, packet);
      final output = arena<Uint8>(_encodedCapacity);
      final size = _library.frame(
        input,
        packet.length,
        output,
        _encodedCapacity,
      );
      if (size == 0) throw StateError('Could not frame the packet');
      return Uint8List.fromList(output.asTypedList(size));
    });
  }

  @override
  List<Uint8List> read(Uint8List bytes) {
    if (_decoder == nullptr) throw StateError('The decoder is closed');
    if (bytes.isEmpty) return const [];
    return using((arena) {
      final input = arena<Uint8>(bytes.length);
      input.asTypedList(bytes.length).setAll(0, bytes);
      final consumed = arena<Size>();
      final output = arena<Uint8>(hdlcPacketCapacity);
      final packets = <Uint8List>[];
      var offset = 0;
      while (offset < bytes.length) {
        final size = _library.read(
          _decoder,
          input + offset,
          bytes.length - offset,
          consumed,
          output,
          hdlcPacketCapacity,
        );
        offset += consumed.value;
        if (size > 0) {
          packets.add(Uint8List.fromList(output.asTypedList(size)));
        }
      }
      return packets;
    });
  }

  @override
  void close() {
    if (_decoder == nullptr) return;
    _library.finalizer.detach(this);
    _library.free(_decoder);
    _decoder = nullptr;
  }
}
