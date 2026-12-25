import 'package:flutter/services.dart';

import '../network/packet_transport.dart';
import 'byte_link.dart';
import 'channel_byte_link.dart';
import 'serial_devices.dart';

const _methods = MethodChannel('org.gregoire.rmobl/usb');
const _data = EventChannel('org.gregoire.rmobl/usb/data');

/// USB serial devices, through UsbSerial.kt on Android and the runner on Linux.
/// One is open at a time.
class ChannelUsbSerial implements SerialDevices {
  const ChannelUsbSerial();

  @override
  String get missing => 'The USB device is no longer attached';

  @override
  String get noneFound => 'No USB device found.';

  @override
  Future<List<SerialDevice>> list() async => [
    for (final device
        in await _methods.invokeListMethod<Map<Object?, Object?>>('list') ??
            const <Map<Object?, Object?>>[])
      (id: '${device['id']}', name: device['name']! as String),
  ];

  @override
  Future<ByteLink> open(SerialDevice device) async {
    try {
      await _methods.invokeMethod<void>('open', {'id': int.parse(device.id)});
    } on PlatformException catch (error) {
      throw ConnectionException(switch (error.code) {
        'gone' => missing,
        'permission' => 'USB permission was refused',
        'driver' => 'This USB device is not supported',
        // Linux only.
        'access' =>
          'No access to the port. Add your user to the dialout group.',
        'busy' => 'Another program is using the USB device',
        _ => 'Could not open the USB device',
      });
    }
    return ChannelByteLink(_methods, _data);
  }

  /// Opening a port does not wait for the device, so there is nothing to end.
  @override
  Future<void> cancel() async {}
}
