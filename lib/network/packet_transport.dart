import 'dart:typed_data';

/// Why a connection could not be opened, in words for the user.
class ConnectionException implements Exception {
  const ConnectionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A connection that carries whole Reticulum packets.
abstract interface class PacketTransport {
  /// Received packets. The stream ends when the connection does.
  Stream<Uint8List> get packets;

  void send(Uint8List packet);

  /// How many packets given to [send] have yet to go.
  int get waiting;

  Future<void> close();
}

/// Delimits packets within a byte stream. Use one per connection.
abstract interface class StreamFraming {
  Uint8List frame(Uint8List packet);

  /// Returns the packets completed by [bytes].
  List<Uint8List> read(Uint8List bytes);

  void close();
}
