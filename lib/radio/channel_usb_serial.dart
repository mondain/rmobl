import 'dart:async';

import 'package:flutter/services.dart';

import '../network/packet_transport.dart';
import 'byte_link.dart';
import 'serial_devices.dart';

const _methods = MethodChannel('org.gregoire.rmobl/usb');
const _data = EventChannel('org.gregoire.rmobl/usb/data');

/// USB serial devices, through UsbSerial.kt. One is open at a time.
class ChannelUsbSerial implements SerialDevices {
  const ChannelUsbSerial();

  @override
  Future<List<SerialDevice>> list() async => [
    for (final device
        in await _methods.invokeListMethod<Map<Object?, Object?>>('list') ??
            const <Map<Object?, Object?>>[])
      (id: device['id']! as int, name: device['name']! as String),
  ];

  @override
  Future<ByteLink> open(SerialDevice device) async {
    try {
      await _methods.invokeMethod<void>('open', {'id': device.id});
    } on PlatformException catch (error) {
      throw ConnectionException(switch (error.code) {
        'gone' => 'The USB device is no longer attached',
        'permission' => 'USB permission was refused',
        'driver' => 'This USB device is not supported',
        _ => 'Could not open the USB device',
      });
    }
    return _UsbLink();
  }
}

class _UsbLink implements ByteLink {
  _UsbLink() {
    _received = _data.receiveBroadcastStream().listen(
      (bytes) => _incoming.add(bytes as Uint8List),
      onError: (Object error) => _incoming.addError(error),
      // Not awaited: it only completes once the listener has it.
      onDone: () => unawaited(_incoming.close()),
    );
  }

  final _incoming = StreamController<Uint8List>();
  late final StreamSubscription<Object?> _received;
  Future<void>? _closing;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> write(Uint8List bytes) =>
      _methods.invokeMethod<void>('write', bytes);

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    await _received.cancel();
    unawaited(_incoming.close());
    await _methods.invokeMethod<void>('close');
  }
}
