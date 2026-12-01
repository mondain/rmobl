import '../network/packet_transport.dart';
import 'byte_link.dart';

typedef SerialDevice = ({String id, String name});

/// The serial radios attached to this device.
abstract interface class SerialDevices {
  /// What to say when the chosen device is no longer there.
  String get missing;

  /// Throws a ConnectionException that says why they cannot be listed.
  Future<List<SerialDevice>> list();

  /// Asks permission if needed. Throws a ConnectionException that says why the
  /// device cannot be opened.
  Future<ByteLink> open(SerialDevice device);
}

/// Opens [chosen] as it is now attached. A device that has been replugged has a
/// new id, so it is then found by its name.
Future<ByteLink> openChosen(SerialDevices devices, SerialDevice chosen) async {
  final attached = await devices.list();
  final now = attached.contains(chosen)
      ? chosen
      : attached.where((device) => device.name == chosen.name).firstOrNull;
  if (now == null) {
    throw ConnectionException(devices.missing);
  }
  return devices.open(now);
}
