import 'package:flutter/services.dart';

import '../network/packet_transport.dart';
import 'byte_link.dart';
import 'channel_byte_link.dart';
import 'serial_devices.dart';

const _methods = MethodChannel('org.gregoire.rmobl/ble');
const _data = EventChannel('org.gregoire.rmobl/ble/data');

/// Paired RNodes on Bluetooth LE, through BleSerial.kt. One is open at a time.
class ChannelBleSerial implements SerialDevices {
  const ChannelBleSerial();

  @override
  String get missing => 'The radio is no longer paired';

  @override
  Future<List<SerialDevice>> list() => _explained(
    () async => [
      for (final device
          in await _methods.invokeListMethod<Map<Object?, Object?>>('list') ??
              const <Map<Object?, Object?>>[])
        (id: device['id']! as String, name: device['name']! as String),
    ],
  );

  @override
  Future<ByteLink> open(SerialDevice device) => _explained(() async {
    await _methods.invokeMethod<void>('open', {'id': device.id});
    return ChannelByteLink(_methods, _data);
  });

  /// The platform fails an open that is closed before it has finished.
  @override
  Future<void> cancel() => _methods.invokeMethod<void>('close');

  static Future<T> _explained<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (error) {
      throw ConnectionException(switch (error.code) {
        'permission' => 'Bluetooth permission was refused',
        'off' => 'Bluetooth is off',
        'unsupported' => 'This device has no Bluetooth LE',
        'unpaired' =>
          "The radio is not paired. Pair it in the phone's Bluetooth settings",
        'unreachable' => 'Could not reach the radio over Bluetooth',
        'service' => 'This device has no RNode Bluetooth service',
        _ => 'Could not open the radio',
      });
    }
  }
}
