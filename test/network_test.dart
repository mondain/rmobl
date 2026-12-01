import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/device/device_screen.dart';
import 'package:rmobl/device/network_card.dart';
import 'package:rmobl/network/announce_node.dart';
import 'package:rmobl/network/network_session.dart';
import 'package:rmobl/network/packet_transport.dart';
import 'package:rmobl/network/tcp_transport.dart';

/// Newline-delimited stand-in; the HDLC framing needs the native library.
class LineFraming implements StreamFraming {
  final _partial = <int>[];
  bool closed = false;

  @override
  Uint8List frame(Uint8List packet) => Uint8List.fromList([...packet, 10]);

  @override
  List<Uint8List> read(Uint8List bytes) {
    final packets = <Uint8List>[];
    for (final byte in bytes) {
      if (byte != 10) {
        _partial.add(byte);
        continue;
      }
      packets.add(Uint8List.fromList(_partial));
      _partial.clear();
    }
    return packets;
  }

  @override
  void close() => closed = true;
}

/// An announce here is [0xaa, id]; the local id is 1.
class FakeNode implements AnnounceNode {
  @override
  Uint8List ensureDestination() => Uint8List.fromList([1]);

  @override
  Uint8List announce(DateTime time) => Uint8List.fromList([0xaa, 1]);

  @override
  Uint8List? readAnnounce(Uint8List packet) =>
      packet.length == 2 && packet[0] == 0xaa
      ? Uint8List.fromList([packet[1]])
      : null;
}

class FakeTransport implements PacketTransport {
  final incoming = StreamController<Uint8List>(sync: true);
  final sent = <Uint8List>[];
  bool closed = false;

  @override
  Stream<Uint8List> get packets => incoming.stream;

  @override
  void send(Uint8List packet) => sent.add(packet);

  @override
  int get waiting => 0;

  @override
  Future<void> close() async => closed = true;

  void hear(int id) => incoming.add(Uint8List.fromList([0xaa, id]));
}

void main() {
  test('TCP transport frames both directions over a real socket', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final accepted = server.first;
    final framing = LineFraming();
    final transport = await TcpTransport.connect(
      InternetAddress.loopbackIPv4.address,
      server.port,
      framing,
    );
    final peer = await accepted;
    addTearDown(peer.destroy);
    final fromClient = StreamIterator(peer);
    final received = StreamIterator(transport.packets);

    transport.send(Uint8List.fromList([1, 2]));
    expect(await fromClient.moveNext(), isTrue);
    expect(fromClient.current, [1, 2, 10]);

    // A packet split across writes arrives whole.
    peer.add([3]);
    await peer.flush();
    peer.add([4, 10, 5, 10]);
    await peer.flush();
    expect(await received.moveNext(), isTrue);
    expect(received.current, [3, 4]);
    expect(await received.moveNext(), isTrue);
    expect(received.current, [5]);

    // The server closing ends the stream and releases the framing.
    peer.destroy();
    expect(await received.moveNext(), isFalse);
    expect(framing.closed, isTrue);
    expect(() => transport.send(Uint8List(1)), throwsStateError);
  });

  test('TCP transport releases the framing when it cannot connect', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    final framing = LineFraming();

    await expectLater(
      TcpTransport.connect('127.0.0.1', port, framing),
      throwsA(isA<SocketException>()),
    );
    expect(framing.closed, isTrue);
  });

  group('session', () {
    late FakeTransport transport;
    late List<(String, int)> connections;
    late NetworkSession session;

    setUp(() {
      transport = FakeTransport();
      connections = [];
      session = NetworkSession(FakeNode(), (host, port) async {
        connections.add((host, port));
        return transport;
      });
    });

    test('rejects a missing host or bad port', () async {
      for (final (host, port) in [('', '4242'), ('h', '0'), ('h', '65536')]) {
        await session.connect(host, port);
        expect(session.state, NetworkState.disconnected);
      }
      expect(connections, isEmpty);
    });

    test('sends nothing until asked', () async {
      await session.connect(' host ', '4242');
      expect(connections, [('host', 4242)]);
      expect(session.state, NetworkState.connected);
      expect(session.destination, '01');
      expect(transport.sent, isEmpty);

      session.announce();
      expect(transport.sent, [
        [0xaa, 1],
      ]);
    });

    test('lists valid announces from others, newest first', () async {
      await session.connect('host', '1');
      transport
        ..hear(2)
        ..hear(3)
        ..hear(1)
        ..incoming.add(Uint8List.fromList([9]))
        ..hear(2);
      expect(session.heard, ['02', '03']);

      for (var id = 2; id < 2 + NetworkSession.maxHeard + 3; id++) {
        transport.hear(id);
      }
      expect(session.heard, hasLength(NetworkSession.maxHeard));
    });

    test('notices the server closing', () async {
      await session.connect('host', '1');
      await transport.incoming.close();
      await pumpEventQueue();
      expect(session.state, NetworkState.disconnected);
      expect(transport.closed, isTrue);
    });

    test('closes a connection that completes after disconnect', () async {
      final connecting = session.connect('host', '1');
      session.disconnect();
      await connecting;
      expect(transport.closed, isTrue);
      expect(session.state, NetworkState.disconnected);
    });

    test('reports a failed connection', () async {
      session = NetworkSession(
        FakeNode(),
        (_, _) async => throw const SocketException('refused'),
      );
      await session.connect('host', '1');
      expect(session.state, NetworkState.disconnected);
      expect(session.message, 'Could not connect.');
    });
  });

  testWidgets('connects only on request and disconnects when hidden', (
    tester,
  ) async {
    final transport = FakeTransport();
    var attempts = 0;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      MaterialApp(
        home: DeviceScreen(
          sections: [
            NetworkCard(
              node: FakeNode(),
              connect: (_, _) async {
                attempts++;
                return transport;
              },
            ),
          ],
        ),
      ),
    );
    expect(attempts, 0);

    await tester.enterText(find.widgetWithText(TextField, 'Host'), 'host');
    await tester.tap(find.text('Connect'));
    await tester.pump();
    expect(find.text('Connected'), findsOneWidget);
    await tester.tap(find.text('Send announce'));
    await tester.pump();
    expect(transport.sent, hasLength(1));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(transport.closed, isTrue);
    expect(find.text('Connect'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
}
