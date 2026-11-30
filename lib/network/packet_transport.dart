import 'dart:typed_data';

/// A connection that carries whole Reticulum packets.
abstract interface class PacketTransport {
  /// Received packets. The stream ends when the connection does.
  Stream<Uint8List> get packets;

  void send(Uint8List packet);

  Future<void> close();
}

/// Delimits packets within a byte stream. Use one per connection.
abstract interface class StreamFraming {
  Uint8List frame(Uint8List packet);

  /// Returns the packets completed by [bytes].
  List<Uint8List> read(Uint8List bytes);

  void close();
}
