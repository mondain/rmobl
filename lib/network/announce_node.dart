import 'dart:typed_data';

/// The local identity's side of Reticulum announces.
abstract interface class AnnounceNode {
  /// The local destination hash, creating the identity on first use.
  Uint8List ensureDestination();

  Uint8List announce(DateTime time);

  /// The announced destination if [packet] is a validly signed announce.
  Uint8List? readAnnounce(Uint8List packet);
}
