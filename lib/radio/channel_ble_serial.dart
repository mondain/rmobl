import 'package:flutter/services.dart';

import '../network/packet_transport.dart';
import 'byte_link.dart';
import 'channel_byte_link.dart';
import 'serial_devices.dart';

const _methods = MethodChannel('org.gregoire.rmobl/ble');
const _data = EventChannel('org.gregoire.rmobl/ble/data');

/// RNodes on Bluetooth LE, through BleSerial.kt, which lists the paired ones, or
/// BleSerial.swift, which lists those it finds. One is open at a time.
class ChannelBleSerial implements SerialDevices {
  const ChannelBleSerial({this.ios = false});

  /// Words what is said for iOS, which handles pairing and permission itself.
  final bool ios;

  @override
  String get missing => ios
      ? 'The radio was not found. Check that it is on and nearby'
      : 'The radio is no longer paired';

  @override
  String get noneFound => ios
      ? 'No RNode found. Check that it is on and nearby, then tap Refresh.'
      : "No paired RNode found. Pair it in the phone's Bluetooth settings.";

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

  Future<T> _explained<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (error) {
      throw ConnectionException(switch (error.code) {
        'permission' when ios =>
          'Bluetooth permission was refused. Allow it for RMobl in Settings',
        'permission' => 'Bluetooth permission was refused',
        'off' => 'Bluetooth is off',
        'unsupported' => 'This device has no Bluetooth LE',
        'unpaired' when ios =>
          'The radio did not pair. Check the PIN; if the radio was reset, '
              'forget it in Settings > Bluetooth',
        'unpaired' =>
          "The radio is not paired. Pair it in the phone's Bluetooth settings",
        'unreachable' => 'Could not reach the radio over Bluetooth',
        'service' => 'This device has no RNode Bluetooth service',
        _ => 'Could not open the radio',
      });
    }
  }
}
