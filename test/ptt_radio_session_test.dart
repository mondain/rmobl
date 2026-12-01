import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/network/packet_transport.dart';
import 'package:rmobl/ptt/ptt_connection.dart';
import 'package:rmobl/ptt/ptt_node.dart';
import 'package:rmobl/ptt/ptt_session.dart';
import 'package:rmobl/ptt/radio_connection.dart';
import 'package:rmobl/radio/byte_link.dart';
import 'package:rmobl/radio/radio_settings.dart';
import 'package:rmobl/radio/radio_voice.dart';
import 'package:rmobl/radio/rnode_transport.dart';
import 'package:rmobl/radio/serial_devices.dart';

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

  PttConnection radio({
    Future<PacketTransport> Function()? open,
    VoicePlan? voice,
  }) => PttConnection(
    voice: voice,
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
    expect(session.message, 'Voice is not available at these settings.');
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
    expect(
      session.message,
      'Linked. Voice is not available at these settings.',
    );
  });

  test('accepting a caller does not offer to talk either', () async {
    await connect();
    transport.deliver(incomingFrom(peer));

    session.accept(peerHex);

    expect(
      session.message,
      'Linked. Voice is not available at these settings.',
    );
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
      (_) async => device,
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
    final connection = radioConnection((_) async => device, settings);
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

  group('giving up a connection', () {
    test('ends an open under way, and the next one connects', () async {
      final opening = Completer<ByteLink>();
      var cancels = 0;
      final first = session.open(
        radioConnection(
          (_) => opening.future,
          settings,
          settle: Duration.zero,
          cancel: () async {
            cancels++;
            opening.completeError(const ConnectionException('Could not open'));
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);

      session.disconnect();
      await first;
      await session.open(
        radioConnection(
          (_) async => FakeRNode(),
          settings,
          settle: Duration.zero,
        ),
      );

      expect(cancels, 1);
      expect(session.state, PttState.connected);
    });

    test('opens nothing when given up while listing', () async {
      final devices = SlowListDevices();
      final connection = radioConnection(
        (cancelled) => openChosen(devices, (
          id: '1',
          name: 'T-Echo',
        ), cancelled: cancelled),
        settings,
        settle: Duration.zero,
      );
      Object? failure;
      final opened = connection.open().then<void>(
        (_) {},
        onError: (Object e) => failure = e,
      );
      await Future<void>.delayed(Duration.zero);

      connection.abandon!();
      devices.listing.complete(devices.devices);
      await opened;

      expect(failure, isA<ConnectionException>());
      expect(devices.opens, 0);
    });

    test('closes a link that arrives late, and sends nothing on it', () async {
      final opening = Completer<ByteLink>();
      final device = FakeRNode();
      final connection = radioConnection(
        (_) => opening.future,
        settings,
        settle: Duration.zero,
        cancel: () async => throw StateError('nothing to cancel'),
      );
      Object? failure;
      final opened = connection.open().then<void>(
        (_) {},
        onError: (Object e) => failure = e,
      );

      connection.abandon!();
      opening.complete(device);
      await opened;

      expect(failure, isA<ConnectionException>());
      expect(device.closed, isTrue);
      expect(device.written, isEmpty);
    });

    testWidgets('leaves a link that is open to be turned off', (tester) async {
      var cancels = 0;
      final device = FakeRNode();
      final connection = radioConnection(
        (_) async => device,
        settings,
        cancel: () async => cancels++,
      );
      connection.open().then<void>((_) {}, onError: (Object _) {});
      await tester.pump(const Duration(milliseconds: 500));

      connection.abandon!();
      await tester.pump(const Duration(seconds: 3));

      expect(cancels, 0);
      expect(device.closed, isTrue);
    });
  });

  group('voice', () {
    // Three 20 ms Opus frames of 15 bytes to a packet.
    const plan = (voice: RadioVoice.opus6, frames: 3);

    Future<void> talking() async {
      await session.open(radio(voice: plan));
      transport.deliver(announceFrom(peer));
      session.select(peerHex);
      transport.deliver(linked(peer));
      transport.deliver(payload([pttAccept]));
    }

    /// A packet of voice, one frame for each of [values].
    Uint8List bundle(int press, int sequence, List<int> values) => payload([
      pttBundle,
      RadioVoice.opus6.id,
      press,
      sequence,
      for (final value in values) ...[value, ...List.filled(14, 0)],
    ]);

    Uint8List end(int press) => payload([pttEnd, press]);

    /// The voice packets and end markers sent: kind, press, then the sequence
    /// and the first byte of each frame.
    List<List<int>> sent() => [
      for (final p in node.payloads)
        if (p.first == pttBundle)
          [p[0], p[2], p[3], for (var at = 4; at < p.length; at += 15) p[at]]
        else if (p.first == pttEnd)
          p,
    ];

    test('says it is ready to talk', () async {
      await talking();

      expect(session.message, 'Ready to talk');
      expect(session.radioVoice, plan);
    });

    test('sends a packet when it is full', () async {
      await talking();
      await session.startTalking();

      harness.audio
        ..speak(1)
        ..speak(2);
      expect(sent(), isEmpty);
      harness.audio.speak(3);

      expect(sent(), [
        [pttBundle, 1, 0, 1, 2, 3],
      ]);
      final packet = node.payloads.last;
      expect(packet[1], RadioVoice.opus6.id);
      expect(packet, hasLength(4 + 3 * 15));
    });

    test('sends what is left, then the end, on release', () async {
      await talking();
      await session.startTalking();
      for (var i = 1; i <= 4; i++) {
        harness.audio.speak(i);
      }

      session.stopTalking();

      expect(sent(), [
        [pttBundle, 1, 0, 1, 2, 3],
        [pttBundle, 1, 1, 4],
        [pttEnd, 1],
      ]);
      expect(harness.radioCodecs.single.closed, isTrue);
    });

    test('numbers each press', () async {
      await talking();
      await session.startTalking();
      session.stopTalking();
      await session.startTalking();
      harness.audio.speak(9);

      session.stopTalking();

      expect(sent(), [
        [pttEnd, 1],
        [pttBundle, 2, 0, 9],
        [pttEnd, 2],
      ]);
    });

    test('records nothing before the peer accepts', () async {
      await session.open(radio(voice: plan));
      transport.deliver(announceFrom(peer));
      session.select(peerHex);
      transport.deliver(linked(peer));

      await session.startTalking();

      expect(harness.audio.captures, 0);
    });

    test('plays what arrives, and records nothing meanwhile', () async {
      await talking();

      transport.deliver(bundle(1, 0, [1, 2]));
      await session.startTalking();

      expect(session.receiving, isTrue);
      expect(harness.audio.heard, [1, 2]);
      expect(harness.audio.captures, 0);
      transport.deliver(end(1));
      expect(session.receiving, isFalse);
      expect(harness.audio.finished, 1);
      expect(harness.radioCodecs.single.closed, isTrue);
    });

    test('plays silence for a missing packet', () async {
      await talking();
      transport.deliver(bundle(1, 0, [1, 2]));

      transport.deliver(bundle(1, 2, [5, 6]));

      expect(harness.audio.heard, [1, 2, -1, -1, 5, 6]);
    });

    test('ignores a repeated or earlier packet', () async {
      await talking();
      transport.deliver(bundle(2, 1, [3]));

      transport.deliver(bundle(2, 1, [3]));
      transport.deliver(bundle(2, 0, [2]));
      transport.deliver(bundle(1, 5, [1]));

      expect(harness.audio.heard, [3]);
    });

    test('ignores a press that has ended', () async {
      await talking();
      transport.deliver(end(1));

      transport.deliver(bundle(1, 0, [1]));

      expect(session.receiving, isFalse);
      expect(harness.audio.heard, isEmpty);
    });

    test('hears the next press after one has ended', () async {
      await talking();
      transport.deliver(bundle(255, 0, [1]));
      transport.deliver(end(255));

      transport.deliver(bundle(0, 0, [2]));

      expect(harness.audio.heard, [1, 2]);
    });

    test('hears a new link that numbers its presses afresh', () async {
      await talking();
      transport.deliver(bundle(7, 0, [1]));
      transport.deliver(end(7));
      transport.deliver(unlinked);
      session.select(peerHex);
      transport.deliver(linked(peer));
      transport.deliver(payload([pttAccept]));

      transport.deliver(bundle(1, 0, [2]));

      expect(harness.audio.heard, [1, 2]);
    });

    test('ignores an unknown mode or a broken packet', () async {
      await talking();

      transport.deliver(payload([pttBundle, 99, 1, 0, 1, 2]));
      transport.deliver(payload([pttBundle, RadioVoice.opus6.id, 1, 0]));
      transport.deliver(payload([pttBundle, RadioVoice.opus6.id, 1, 0, 1, 2]));
      transport.deliver(payload([pttBundle]));

      expect(session.receiving, isFalse);
      expect(harness.audio.started, 0);
    });

    testWidgets('goes on with a press after a quiet spell', (tester) async {
      await talking();
      transport.deliver(bundle(1, 0, [1]));
      // Two packets of 60 ms, and one second.
      await tester.pump(const Duration(milliseconds: 1100));
      expect(session.receiving, isTrue);
      await tester.pump(const Duration(milliseconds: 40));
      expect(session.receiving, isFalse);

      transport.deliver(bundle(1, 1, [2]));

      expect(harness.audio.heard, [1, 2]);
      session.disconnect();
      await tester.pump(const Duration(seconds: 11));
    });

    test('drops audio while the radio is not taking packets', () async {
      await talking();
      await session.startTalking();
      transport.waiting = 2;
      for (var i = 1; i <= 3; i++) {
        harness.audio.speak(i);
      }
      expect(sent(), isEmpty);
      expect(session.message, 'The radio cannot keep up.');

      transport.waiting = 0;
      for (var i = 4; i <= 6; i++) {
        harness.audio.speak(i);
      }
      transport.waiting = 5;
      session.stopTalking();

      expect(sent(), [
        [pttBundle, 1, 1, 4, 5, 6],
        [pttEnd, 1],
      ]);
    });

    test('lets go of the codecs when disconnected mid-press', () async {
      await talking();
      await session.startTalking();
      harness.audio.speak(1);

      session.disconnect();

      expect(harness.audio.capturing, isFalse);
      expect(harness.radioCodecs.single.closed, isTrue);
    });
  });
}

/// Devices whose list arrives only when the test says so.
class SlowListDevices extends FakeSerialDevices {
  final listing = Completer<List<SerialDevice>>();

  @override
  Future<List<SerialDevice>> list() => listing.future;
}
