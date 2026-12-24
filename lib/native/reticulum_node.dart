import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'native_library.dart';
import 'stamp.dart';

// Dart bindings for native/node_bridge.h. Only import this where dart:ffi and
// the packaged libraries are available.

const destinationSize = 16;
const _packetCapacity = 500;

/// The process-wide local identity held by librmobl_reticulum. The identity
/// lives only in memory. Use it from one isolate.
class ReticulumNode {
  ReticulumNode._(DynamicLibrary library)
    : _start = library.lookupFunction<Int Function(), int Function()>(
        'rmobl_node_start',
      ),
      _destination = library
          .lookupFunction<
            Int Function(Pointer<Uint8>),
            int Function(Pointer<Uint8>)
          >('rmobl_node_destination'),
      _stampMaterial = library
          .lookupFunction<
            Int Function(Pointer<Uint8>),
            int Function(Pointer<Uint8>)
          >('rmobl_node_stamp_material'),
      _setStamp = library
          .lookupFunction<
            Int Function(Pointer<Uint8>),
            int Function(Pointer<Uint8>)
          >('rmobl_node_set_stamp'),
      _announce = library
          .lookupFunction<
            Size Function(Uint32, Pointer<Uint8>, Size),
            int Function(int, Pointer<Uint8>, int)
          >('rmobl_node_announce'),
      _readAnnounce = library
          .lookupFunction<
            Int Function(Pointer<Uint8>, Size, Pointer<Uint8>),
            int Function(Pointer<Uint8>, int, Pointer<Uint8>)
          >('rmobl_node_read_announce');

  static final instance = ReticulumNode._(
    openNativeLibrary('librmobl_reticulum.so'),
  );

  final int Function() _start;
  final int Function(Pointer<Uint8>) _destination;
  final int Function(Pointer<Uint8>) _stampMaterial;
  final int Function(Pointer<Uint8>) _setStamp;
  final int Function(int, Pointer<Uint8>, int) _announce;
  final int Function(Pointer<Uint8>, int, Pointer<Uint8>) _readAnnounce;

  /// Generates a new identity, replacing any earlier one. Announces carry a
  /// network stamp once one has been found for it, some seconds later.
  void start() {
    if (_start() != 1) throw StateError('Could not create an identity');
    // Without a stamp, announces still reach peers that do not require one.
    unawaited(_findStamp().catchError((Object _) {}));
  }

  Future<void> _findStamp() async {
    final material = using((arena) {
      final output = arena<Uint8>(stampMaterialSize);
      if (_stampMaterial(output) != 1) throw StateError('There is no identity');
      return Uint8List.fromList(output.asTypedList(stampMaterialSize));
    });
    final stamp = await findStamp(material);
    // Refused if the identity has been replaced since.
    using((arena) {
      final input = arena<Uint8>(stampSize);
      input.asTypedList(stampSize).setAll(0, stamp);
      _setStamp(input);
    });
  }

  /// The local destination hash, or null before [start].
  Uint8List? get destination => using((arena) {
    final output = arena<Uint8>(destinationSize);
    return _destination(output) == 1
        ? Uint8List.fromList(output.asTypedList(destinationSize))
        : null;
  });

  /// An announce packet for the local destination. Requires [start].
  Uint8List announce(DateTime time) => using((arena) {
    final output = arena<Uint8>(_packetCapacity);
    final size = _announce(
      time.millisecondsSinceEpoch ~/ 1000,
      output,
      _packetCapacity,
    );
    if (size == 0) throw StateError('Could not create an announce');
    return Uint8List.fromList(output.asTypedList(size));
  });

  /// The announced destination if [packet] is an announce with a valid
  /// signature, otherwise null.
  Uint8List? readAnnounce(Uint8List packet) {
    if (packet.isEmpty) return null;
    return using((arena) {
      final input = arena<Uint8>(packet.length);
      input.asTypedList(packet.length).setAll(0, packet);
      final output = arena<Uint8>(destinationSize);
      return _readAnnounce(input, packet.length, output) == 1
          ? Uint8List.fromList(output.asTypedList(destinationSize))
          : null;
    });
  }
}
