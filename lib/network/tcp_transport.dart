import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'packet_transport.dart';

/// A client connection to a Reticulum TCPServerInterface.
class TcpTransport implements PacketTransport {
  // A socket takes what it is given.
  @override
  int get waiting => 0;

  TcpTransport._(this._socket, this._framing) {
    _socket.listen(
      _receive,
      onError: (Object _) => close(),
      onDone: close,
      cancelOnError: true,
    );
    // Failed writes are reported here.
    unawaited(_socket.done.then<void>((_) {}, onError: (Object _) => close()));
  }

  /// Takes ownership of [framing] and closes it with the connection.
  static Future<TcpTransport> connect(
    String host,
    int port,
    StreamFraming framing, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    try {
      final socket = await Socket.connect(host, port, timeout: timeout);
      socket.setOption(SocketOption.tcpNoDelay, true);
      return TcpTransport._(socket, framing);
    } catch (_) {
      framing.close();
      rethrow;
    }
  }

  final Socket _socket;
  final StreamFraming _framing;
  final _packets = StreamController<Uint8List>();
  bool _closed = false;

  @override
  Stream<Uint8List> get packets => _packets.stream;

  void _receive(Uint8List bytes) {
    if (_closed) return;
    _framing.read(bytes).forEach(_packets.add);
  }

  @override
  void send(Uint8List packet) {
    if (_closed) throw StateError('The connection is closed');
    _socket.add(_framing.frame(packet));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _socket.destroy();
    _framing.close();
    // Not awaited: the future only completes once someone has listened.
    unawaited(_packets.close());
  }
}
