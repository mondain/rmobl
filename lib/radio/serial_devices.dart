import 'byte_link.dart';

typedef SerialDevice = ({int id, String name});

/// The serial radios attached to this device.
abstract interface class SerialDevices {
  Future<List<SerialDevice>> list();

  /// Asks permission if needed. Throws a ConnectionException that says why the
  /// device cannot be opened.
  Future<ByteLink> open(SerialDevice device);
}
