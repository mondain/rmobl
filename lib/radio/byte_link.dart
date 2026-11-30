import 'dart:typed_data';

/// A serial connection to a radio.
abstract interface class ByteLink {
  /// Closes when the connection is lost.
  Stream<Uint8List> get incoming;

  Future<void> write(Uint8List bytes);

  Future<void> close();
}
