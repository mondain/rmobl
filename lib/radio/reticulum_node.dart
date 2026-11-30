import 'dart:typed_data';

/// The parts of Reticulum the radio screen uses. See `native/node_bridge.h`.
abstract interface class ReticulumNode {
  /// The local destination hash.
  Uint8List get destination;

  Uint8List announce(DateTime now);

  /// The announced destination hash when [packet] is a validly signed
  /// announce, otherwise null.
  Uint8List? readAnnounce(Uint8List packet);
}
