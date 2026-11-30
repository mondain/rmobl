import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rmobl/native/hdlc.dart';
import 'package:rmobl/native/reticulum_node.dart';
import 'package:rmobl/network/native_announce_node.dart';
import 'package:rmobl/network/network_session.dart';
import 'package:rmobl/network/tcp_transport.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('HDLC escapes and rejoins split frames', () {
    final framing = HdlcFraming();
    addTearDown(framing.close);
    final packet = Uint8List.fromList([1, 0x7e, 0x7d, 0]);
    final framed = framing.frame(packet);
    expect(framed, [0x7e, 1, 0x7d, 0x5e, 0x7d, 0x5d, 0, 0x7e]);

    expect(framing.read(Uint8List.sublistView(framed, 0, 3)), isEmpty);
    final rest = [...framed.sublist(3), ...framed];
    expect(framing.read(Uint8List.fromList(rest)), [packet, packet]);
    expect(() => framing.frame(Uint8List(0)), throwsArgumentError);
    expect(
      () => framing.frame(Uint8List(hdlcPacketCapacity + 1)),
      throwsArgumentError,
    );
  });

  test('announces cross a loopback TCP connection', () async {
    const node = NativeAnnounceNode();
    // An announce from an identity that is then replaced stands in for a peer.
    ReticulumNode.instance.start();
    final peerDestination = node.ensureDestination();
    final peerAnnounce = node.announce(DateTime.now());
    ReticulumNode.instance.start();
    final own = node.ensureDestination();

    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final accepted = server.first;
    final session = NetworkSession(
      node,
      (host, port) => TcpTransport.connect(host, port, HdlcFraming()),
    );
    addTearDown(session.dispose);
    await session.connect('127.0.0.1', '${server.port}');
    expect(session.state, NetworkState.connected);
    final peer = await accepted;
    addTearDown(peer.destroy);

    final serverFraming = HdlcFraming();
    addTearDown(serverFraming.close);
    final sent = Completer<Uint8List>();
    peer.listen((bytes) {
      for (final packet in serverFraming.read(bytes)) {
        sent.complete(packet);
      }
    });

    session.announce();
    final received = await sent.future.timeout(const Duration(seconds: 5));
    expect(node.readAnnounce(received), own);

    final heard = Completer<void>();
    session.addListener(() {
      if (session.heard.isNotEmpty && !heard.isCompleted) heard.complete();
    });
    peer.add(serverFraming.frame(peerAnnounce));
    await heard.future.timeout(const Duration(seconds: 5));
    expect(session.heard, [hexString(peerDestination)]);
  });
}
