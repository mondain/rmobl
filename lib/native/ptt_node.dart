import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../ptt/ptt_identity.dart';
import '../ptt/ptt_node.dart';
import 'native_library.dart';
import 'stamp.dart';

// Dart bindings for native/ptt_bridge.h. Only import this where dart:ffi and
// the packaged libraries are available.

const _destinationSize = 16;
const _packetCapacity = 500;
const _payloadCapacity = 400;

typedef _Ptt = Pointer<Void>;
typedef _CreateNative = _Ptt Function(Pointer<Uint8>, Uint32);
typedef _Create = _Ptt Function(Pointer<Uint8>, int);
typedef _AddressNative = Int Function(Pointer<Uint8>, Pointer<Uint8>);
typedef _Address = int Function(Pointer<Uint8>, Pointer<Uint8>);
typedef _FreeNative = Void Function(_Ptt);
typedef _TimedNative = Int Function(_Ptt, Uint64, Uint64);
typedef _Timed = int Function(_Ptt, int, int);
typedef _TellNative = Int Function(_Ptt, Pointer<Uint8>, Int, Uint64, Uint64);
typedef _Tell = int Function(_Ptt, Pointer<Uint8>, int, int, int);
typedef _DataNative = Int Function(_Ptt, Pointer<Uint8>, Size, Uint64, Uint64);
typedef _Data = int Function(_Ptt, Pointer<Uint8>, int, int, int);

final class _PttLibrary {
  _PttLibrary(DynamicLibrary library)
    : newKey = library
          .lookupFunction<
            Int Function(Pointer<Uint8>),
            int Function(Pointer<Uint8>)
          >('rmobl_ptt_new_key'),
      create = library.lookupFunction<_CreateNative, _Create>(
        'rmobl_ptt_create',
      ),
      free = library.lookupFunction<_FreeNative, void Function(_Ptt)>(
        'rmobl_ptt_free',
      ),
      finalizer = NativeFinalizer(
        library.lookup<NativeFunction<_FreeNative>>('rmobl_ptt_free').cast(),
      ),
      destination = library
          .lookupFunction<
            Int Function(_Ptt, Pointer<Uint8>),
            int Function(_Ptt, Pointer<Uint8>)
          >('rmobl_ptt_destination'),
      stampMaterial = library
          .lookupFunction<
            Int Function(_Ptt, Pointer<Uint8>),
            int Function(_Ptt, Pointer<Uint8>)
          >('rmobl_ptt_stamp_material'),
      setStamp = library
          .lookupFunction<
            Int Function(_Ptt, Pointer<Uint8>),
            int Function(_Ptt, Pointer<Uint8>)
          >('rmobl_ptt_set_stamp'),
      announce = library.lookupFunction<_TimedNative, _Timed>(
        'rmobl_ptt_announce',
      ),
      address = library.lookupFunction<_AddressNative, _Address>(
        'rmobl_ptt_messaging_address',
      ),
      tell = library.lookupFunction<_TellNative, _Tell>('rmobl_ptt_tell'),
      call = library
          .lookupFunction<
            Int Function(_Ptt, Pointer<Uint8>, Uint64, Uint64),
            int Function(_Ptt, Pointer<Uint8>, int, int)
          >('rmobl_ptt_call'),
      hangUp = library.lookupFunction<_TimedNative, _Timed>(
        'rmobl_ptt_hang_up',
      ),
      send = library.lookupFunction<_DataNative, _Data>('rmobl_ptt_send'),
      input = library.lookupFunction<_DataNative, _Data>('rmobl_ptt_input'),
      tick = library.lookupFunction<_TimedNative, _Timed>('rmobl_ptt_tick'),
      next = library
          .lookupFunction<
            Int Function(_Ptt, Pointer<Uint8>, Size, Pointer<Size>),
            int Function(_Ptt, Pointer<Uint8>, int, Pointer<Size>)
          >('rmobl_ptt_next');

  static final instance = _PttLibrary(
    openNativeLibrary('librmobl_reticulum.so'),
  );

  final int Function(Pointer<Uint8>) newKey;
  final _Create create;
  final void Function(_Ptt) free;
  final NativeFinalizer finalizer;
  final int Function(_Ptt, Pointer<Uint8>) destination;
  final int Function(_Ptt, Pointer<Uint8>) stampMaterial;
  final int Function(_Ptt, Pointer<Uint8>) setStamp;
  final _Timed announce;
  final _Tell tell;
  final _Address address;
  final int Function(_Ptt, Pointer<Uint8>, int, int) call;
  final _Timed hangUp;
  final _Data send;
  final _Data input;
  final _Timed tick;
  final int Function(_Ptt, Pointer<Uint8>, int, Pointer<Size>) next;
}

/// A [PttNode] in librmobl_reticulum.
final class NativePttNode implements PttNode, Finalizable {
  /// Uses the private [identity], as made by [newIdentity]. [bitrate] is the
  /// interface's in bits per second, or 0 for a fast network.
  NativePttNode(Uint8List identity, {int bitrate = 0})
    : _library = _PttLibrary.instance {
    if (identity.length != identitySize) {
      throw ArgumentError.value(identity.length, 'identity');
    }
    _handle = using((arena) {
      final key = arena<Uint8>(identitySize);
      key.asTypedList(identitySize).setAll(0, identity);
      final handle = _library.create(key, bitrate);
      key.asTypedList(identitySize).fillRange(0, identitySize, 0);
      return handle;
    });
    if (_handle == nullptr) throw StateError('Could not use the identity');
    _library.finalizer.attach(this, _handle, detach: this);
  }

  static Uint8List newIdentity() => using((arena) {
    final key = arena<Uint8>(identitySize);
    if (_PttLibrary.instance.newKey(key) != 1) {
      throw StateError('Could not create an identity');
    }
    final identity = Uint8List.fromList(key.asTypedList(identitySize));
    key.asTypedList(identitySize).fillRange(0, identitySize, 0);
    return identity;
  });

  /// The LXMF delivery destination of [identity], which Sideband shows.
  static Uint8List messagingAddress(Uint8List identity) {
    if (identity.length != identitySize) {
      throw ArgumentError.value(identity.length, 'identity');
    }
    return using((arena) {
      final key = arena<Uint8>(identitySize);
      key.asTypedList(identitySize).setAll(0, identity);
      final output = arena<Uint8>(_destinationSize);
      final found = _PttLibrary.instance.address(key, output);
      key.asTypedList(identitySize).fillRange(0, identitySize, 0);
      if (found != 1) throw StateError('Could not use the identity');
      return Uint8List.fromList(output.asTypedList(_destinationSize));
    });
  }

  final _PttLibrary _library;
  late _Ptt _handle;
  final _clock = Stopwatch()..start();

  int get _unixSeconds => DateTime.now().millisecondsSinceEpoch ~/ 1000;
  // Offset so the first call is not at time zero.
  int get _now => _clock.elapsedMilliseconds + 1;

  _Ptt get _open {
    if (_handle == nullptr) throw StateError('The node is closed');
    return _handle;
  }

  @override
  Uint8List get destination => using((arena) {
    final output = arena<Uint8>(_destinationSize);
    if (_library.destination(_open, output) != 1) {
      throw StateError('There is no destination');
    }
    return Uint8List.fromList(output.asTypedList(_destinationSize));
  });

  @override
  Uint8List get stampMaterial => using((arena) {
    final output = arena<Uint8>(stampMaterialSize);
    if (_library.stampMaterial(_open, output) != 1) {
      throw StateError('There is no destination');
    }
    return Uint8List.fromList(output.asTypedList(stampMaterialSize));
  });

  @override
  bool setStamp(Uint8List stamp) {
    if (stamp.length != stampSize) return false;
    return using((arena) {
      final input = arena<Uint8>(stampSize);
      input.asTypedList(stampSize).setAll(0, stamp);
      return _library.setStamp(_open, input) == 1;
    });
  }

  @override
  void announce() {
    _library.announce(_open, _unixSeconds, _now);
  }

  @override
  bool tell(Uint8List destination, PttPresence presence) => _to(
    destination,
    (input) => _library.tell(_open, input, presence.index, _unixSeconds, _now),
  );

  @override
  bool call(Uint8List destination) => _to(
    destination,
    (input) => _library.call(_open, input, _unixSeconds, _now),
  );

  /// Runs [function] with [destination] copied into native memory.
  bool _to(Uint8List destination, int Function(Pointer<Uint8>) function) {
    if (destination.length != _destinationSize) {
      throw ArgumentError.value(destination.length, 'destination');
    }
    return using((arena) {
      final input = arena<Uint8>(_destinationSize);
      input.asTypedList(_destinationSize).setAll(0, destination);
      return function(input) == 1;
    });
  }

  @override
  void hangUp() {
    _library.hangUp(_open, _unixSeconds, _now);
  }

  @override
  bool send(Uint8List payload) =>
      payload.isNotEmpty &&
      payload.length <= _payloadCapacity &&
      _pass(_library.send, payload);

  @override
  void input(Uint8List packet) {
    // Anything longer than a Reticulum packet is not one.
    if (packet.isNotEmpty && packet.length <= _packetCapacity) {
      _pass(_library.input, packet);
    }
  }

  bool _pass(_Data function, Uint8List data) => using((arena) {
    final input = arena<Uint8>(data.length);
    input.asTypedList(data.length).setAll(0, data);
    return function(_open, input, data.length, _unixSeconds, _now) == 1;
  });

  @override
  void tick() {
    _library.tick(_open, _unixSeconds, _now);
  }

  @override
  PttEvent? next() => using((arena) {
    final data = arena<Uint8>(_packetCapacity);
    final size = arena<Size>();
    final type = _library.next(_open, data, _packetCapacity, size);
    // Values mirror rmobl_ptt_event.
    if (type == 0) return null;
    final bytes = Uint8List.fromList(data.asTypedList(size.value));
    return switch (type) {
      1 => PttSend(bytes),
      2 => PttPeer(bytes, PttPresence.joining),
      3 => PttLinked(bytes),
      4 => const PttUnlinked(),
      5 => PttPayload(bytes),
      6 => PttIncoming(bytes),
      7 => PttPeer(bytes, PttPresence.here),
      8 => PttPeer(bytes, PttPresence.leaving),
      _ => throw StateError('Unknown event $type'),
    };
  });

  @override
  void close() {
    if (_handle == nullptr) return;
    _library.finalizer.detach(this);
    _library.free(_handle);
    _handle = nullptr;
  }
}
