import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/network/packet_transport.dart';
import 'package:rmobl/ptt/ptt_connection.dart';
import 'package:rmobl/ptt/ptt_node.dart';
import 'package:rmobl/ptt/ptt_session.dart';
import 'package:rmobl/ptt/radio_connection.dart';
import 'package:rmobl/radio/radio_settings.dart';
import 'package:rmobl/radio/rnode_transport.dart';

import 'ptt_fakes.dart';
import 'radio/fake_rnode.dart';

const settings = RadioSettings(
  frequency: 920000000,
  bandwidth: 500000,
  spreadingFactor: 8,
  codingRate: 5,
  txPower: 2,
);

void main() {
  late PttHarness harness;
  late FakePttNode node;
  late FakeTransport transport;
  late PttSession session;
  late int opens;

  setUp(() {
    harness = PttHarness();
    node = harness.node;
    transport = harness.transport;
    session = harness.session;
    opens = 0;
  });
  tearDown(() => session.dispose());

  PttConnection radio({Future<PacketTransport> Function()? open}) =>
      PttConnection(
        open: () {
          opens++;
          return open?.call() ?? Future.value(transport);
        },
        bitrate: 12500,
        timing: PttTiming.radio,
        radio: true,
        lostMessage: 'The radio was disconnected.',
      );

  Future<void> connect() => session.open(radio());

  /// Connected, with a link to [peer] that it has accepted.
  Future<void> link() async {
    await connect();
    transport.deliver(announceFrom(peer));
    session.select(peerHex);
    transport.deliver(linked(peer));
    transport.deliver(payload([pttAccept]));
  }

  int told(PttPresence presence) =>
      node.told.where((entry) => entry.$2 == presence).length;

  /// How many times the caller has been asked for.
  int asks() => node.payloads.where((p) => p.first == pttAsk).length;

  test('gives the node the radio bitrate', () async {
    await connect();
    expect(harness.usedBitrate, 12500);
    expect(session.overRadio, isTrue);
  });

  test('gives the node no bitrate for a server', () async {
    await session.connect('hub', '4242');
    expect(harness.usedBitrate, 0);
    expect(session.overRadio, isFalse);
  });

  testWidgets('sends heartbeats every 5 minutes', (tester) async {
    await connect();
    transport.deliver(hereFrom(peer));

    await tester.pump(const Duration(minutes: 4, seconds: 59));
    expect(told(PttPresence.here), 0);
    await tester.pump(const Duration(seconds: 1));

    expect(told(PttPresence.here), 1);
    session.disconnect();
    await tester.pump();
  });

  testWidgets('drops a silent peer after 16 minutes', (tester) async {
    await connect();
    transport.deliver(hereFrom(peer));

    await tester.pump(const Duration(minutes: 15, seconds: 59));
    expect(session.peers, [peerHex]);
    await tester.pump(const Duration(seconds: 1));

    expect(session.peers, isEmpty);
    session.disconnect();
    await tester.pump();
  });

  testWidgets('asks again every 10 s', (tester) async {
    await connect();
    transport.deliver(announceFrom(peer));
    session.select(peerHex);
    transport.deliver(linked(peer));

    await tester.pump(const Duration(seconds: 9));
    expect(asks(), 0);
    await tester.pump(const Duration(seconds: 1));

    expect(asks(), 1);
    session.disconnect();
    await tester.pump();
  });

  testWidgets('a caller waits 90 s for an answer', (tester) async {
    await connect();
    transport.deliver(incomingFrom(peer));

    await tester.pump(const Duration(seconds: 89));
    expect(session.caller, peerHex);
    await tester.pump(const Duration(seconds: 1));

    expect(session.caller, isNull);
    session.disconnect();
    await tester.pump();
  });

  test('does not record over radio', () async {
    await link();

    await session.startTalking();

    expect(harness.audio.captures, 0);
    expect(session.message, 'Talking is not available over radio yet.');
  });

  test('does not play audio that arrives over radio', () async {
    await link();

    transport.deliver(payload([pttAudio, 7]));

    expect(harness.audio.started, 0);
    expect(session.receiving, isFalse);
  });

  test('says it is linked without offering to talk', () async {
    await link();

    expect(session.linkedPeer, peerHex);
    expect(session.message, 'Linked. Talking is not available over radio yet.');
  });

  test('accepting a caller does not offer to talk either', () async {
    await connect();
    transport.deliver(incomingFrom(peer));

    session.accept(peerHex);

    expect(session.message, 'Linked. Talking is not available over radio yet.');
  });

  test('announces only while connected', () async {
    session.announce();
    await connect();
    transport.sent.clear();

    session.announce();

    expect(transport.sentText, ['announce']);
  });

  test('shows disconnecting until the radio is off', () async {
    await link();
    transport.sent.clear();
    final off = transport.holdClose = Completer<void>();

    session.disconnect();
    await Future<void>.delayed(Duration.zero);

    expect(session.state, PttState.disconnecting);
    expect(transport.sentText, containsAllInOrder(['leaving', 'hangup']));
    expect(transport.closed, isFalse);

    off.complete();
    await Future<void>.delayed(Duration.zero);
    expect(session.state, PttState.disconnected);
    expect(session.message, 'Disconnected.');
    expect(transport.closed, isTrue);
  });

  test('ignores connect while disconnecting', () async {
    await connect();
    transport.holdClose = Completer<void>();
    session.disconnect();

    await session.open(radio());
    await session.connect('hub', '4242');

    expect(opens, 1);
    expect(harness.address, isNull);
    expect(session.state, PttState.disconnecting);
    transport.holdClose!.complete();
  });

  test('abandons a radio that opens after disconnect', () async {
    final opening = Completer<PacketTransport>();
    final first = session.open(radio(open: () => opening.future));
    await Future<void>.delayed(Duration.zero);

    session.disconnect();
    expect(session.state, PttState.disconnected);
    // Not before the first radio has been let go.
    final second = session.open(radio(open: () async => FakeTransport()));
    await Future<void>.delayed(Duration.zero);
    expect(opens, 1);

    opening.complete(transport);
    await first;
    await second;

    expect(transport.closed, isTrue);
    expect(opens, 2);
    expect(session.state, PttState.connected);
  });

  test('reports a lost radio', () async {
    await connect();

    await transport.incoming.close();

    expect(session.state, PttState.disconnected);
    expect(session.message, 'The radio was disconnected.');
    expect(transport.closed, isTrue);
  });

  test('shows why the radio did not open', () async {
    await session.open(
      radio(
        open: () async => throw const ConnectionException('No RNode answered'),
      ),
    );

    expect(session.state, PttState.disconnected);
    expect(session.message, 'No RNode answered.');
  });

  testWidgets('configures an RNode and carries packets over it', (
    tester,
  ) async {
    final device = FakeRNode();
    final connection = radioConnection(
      () async => device,
      settings,
      settle: Duration.zero,
    );
    PacketTransport? opened;
    connection.open().then((transport) => opened = transport);
    for (var i = 0; i < 10 && opened == null; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }

    expect(opened, isA<RNodeTransport>());
    expect(connection.bitrate, 12500);
    expect(connection.radio, isTrue);
    expect(connection.timing, PttTiming.radio);
    expect(
      device.written.map((f) => f.command),
      containsAll([1, 2, 3, 4, 5, 6]),
    );
    final closing = opened!.close();
    await tester.pump(const Duration(seconds: 11));
    await closing;
  });

  test('a server does not wait for an abandoned radio', () async {
    final opening = Completer<PacketTransport>();
    unawaited(session.open(radio(open: () => opening.future)));
    await Future<void>.delayed(Duration.zero);
    session.disconnect();

    await session.connect('hub', '4242');

    expect(session.state, PttState.connected);
    expect(harness.address, 'hub:4242');
    opening.complete(FakeTransport());
  });

  test('tells an opening connection to stop', () async {
    var abandoned = 0;
    final opening = Completer<PacketTransport>();
    final first = session.open(
      PttConnection(
        open: () => opening.future,
        abandon: () => abandoned++,
        radio: true,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(abandoned, 0);

    session.disconnect();
    expect(abandoned, 1);
    opening.complete(transport);
    await first;
  });

  testWidgets('does not turn the radio on after being abandoned', (
    tester,
  ) async {
    final device = FakeRNode();
    final connection = radioConnection(() async => device, settings);
    Object? failure;
    connection.open().then<void>((_) {}, onError: (Object e) => failure = e);
    await tester.pump(const Duration(milliseconds: 500));

    connection.abandon!();
    await tester.pump(const Duration(seconds: 3));

    expect(failure, isA<ConnectionException>());
    expect(
      device.written.any((f) => f.command == 6 && f.data.first == 1),
      isFalse,
    );
    expect(
      device.written.any((f) => f.command >= 1 && f.command <= 5),
      isFalse,
    );
    expect(device.closed, isTrue);
  });
}
