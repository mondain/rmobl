import 'dart:async';

import 'package:flutter/foundation.dart';

import 'announce_node.dart';
import 'packet_transport.dart';

typedef Connect = Future<PacketTransport> Function(String host, int port);

enum NetworkState { disconnected, connecting, connected }

String hexString(Uint8List bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

/// One user-initiated connection that sends announces on request and lists the
/// valid ones it receives.
class NetworkSession extends ChangeNotifier {
  NetworkSession(this._node, this._connect);

  static const maxHeard = 50;

  final AnnounceNode _node;
  final Connect _connect;

  NetworkState _state = NetworkState.disconnected;
  String _message = '';
  String? _destination;
  final _heard = <String>[];
  PacketTransport? _transport;
  // Raised to abandon whatever is in progress.
  int _generation = 0;
  bool _disposed = false;

  NetworkState get state => _state;
  String get message => _message;

  /// The local destination, known once a connection has been attempted.
  String? get destination => _destination;

  /// Announced destinations, most recent first.
  List<String> get heard => List.unmodifiable(_heard);

  Future<void> connect(String host, String port) async {
    if (_state != NetworkState.disconnected) return;
    final number = int.tryParse(port.trim());
    if (host.trim().isEmpty || number == null || number < 1 || number > 65535) {
      _set(
        NetworkState.disconnected,
        'Enter a host and a port from 1 to 65535.',
      );
      return;
    }
    final generation = ++_generation;
    _heard.clear();
    _set(NetworkState.connecting, 'Connecting');
    try {
      _destination = hexString(_node.ensureDestination());
      final transport = await _connect(host.trim(), number);
      if (generation != _generation) {
        await transport.close();
        return;
      }
      _transport = transport;
      transport.packets.listen(
        (packet) {
          if (generation == _generation) _receive(packet);
        },
        onDone: () {
          if (generation == _generation) _drop('The connection closed.');
        },
      );
      _set(NetworkState.connected, 'Connected');
    } catch (_) {
      if (generation == _generation) _drop('Could not connect.');
    }
  }

  void _receive(Uint8List packet) {
    // Anything that is not a valid announce is ignored.
    final announced = _node.readAnnounce(packet);
    if (announced == null) return;
    final destination = hexString(announced);
    if (destination == _destination) return;
    _heard
      ..remove(destination)
      ..insert(0, destination);
    if (_heard.length > maxHeard) _heard.removeLast();
    _set(_state, _message);
  }

  void announce() {
    final transport = _transport;
    if (transport == null) return;
    try {
      transport.send(_node.announce(DateTime.now()));
      _set(_state, 'Announce sent');
    } catch (_) {
      _drop('Could not send the announce.');
    }
  }

  void disconnect() {
    if (_state != NetworkState.disconnected) _drop('Disconnected.');
  }

  void _drop(String message) {
    _generation++;
    final transport = _transport;
    _transport = null;
    unawaited(transport?.close().catchError((Object _) {}));
    _set(NetworkState.disconnected, message);
  }

  void _set(NetworkState state, String message) {
    if (_disposed) return;
    _state = state;
    _message = message;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    disconnect();
    super.dispose();
  }
}
