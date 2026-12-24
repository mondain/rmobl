import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/call/call_controller.dart';
import 'package:rmobl/ptt/ptt_connection.dart';
import 'package:rmobl/ptt/ptt_session.dart';

import 'ptt_fakes.dart';

const _offer = 6, _answer = 7, _decline = 8, _audio = 9;
const _ringing = 10, _still = 11;

void main() {
  late PttHarness harness;
  late PttSession session;
  late CallController calls;

  setUp(() {
    harness = PttHarness();
    session = harness.session;
    calls = session.calls!;
  });
  tearDown(() => session.dispose());

  FakePttNode node() => harness.node;
  FakeCallDevice device() => harness.device;
  List<int> sent() => [for (final p in node().payloads) p.first];
  int count(int type) => sent().where((t) => t == type).length;

  Future<void> connect() => session.connect('hub', '4242');
  void deliver(List<int> bytes) => harness.transport.deliver(payload(bytes));

  /// Start call to the peer, with the link up.
  Future<void> calling() async {
    await connect();
    harness.transport.deliver(announceFrom(peer));
    await calls.start(peerHex);
    harness.transport.deliver(linked(peer));
  }

  /// The peer's offer has arrived.
  Future<void> ringing() async {
    await connect();
    harness.transport.deliver(incomingFrom(peer));
    deliver([_offer]);
  }

  testWidgets('start sends an offer once linked', (tester) async {
    await calling();

    expect(node().calls, [peerHex]);
    expect(sent(), [_offer]);
    expect(calls.state, CallState.calling);
    expect(calls.peer, peerHex);
    expect(harness.audio.capturing, isFalse);
    session.disconnect();
  });

  testWidgets('an offer rings, even from an auto-accept contact', (
    tester,
  ) async {
    session.trust({peerHex});

    await ringing();

    expect(calls.state, CallState.ringingIn);
    expect(calls.peer, peerHex);
    expect(sent(), contains(_ringing));
    expect(sent(), isNot(contains(_answer)));
    expect(device().log, ['ring']);
    expect(harness.audio.capturing, isFalse);
    // Not offered as a push-to-talk caller or link.
    expect(session.caller, isNull);
    expect(session.linkedPeer, isNull);
    session.disconnect();
  });

  testWidgets('answer starts audio both ways', (tester) async {
    await ringing();

    await calls.answer();
    await tester.pump();
    harness.audio.speak(5);
    for (var i = 0; i < 3; i++) {
      deliver([_audio, 0, i, 7 + i]);
    }
    await tester.pump(const Duration(milliseconds: 100));

    expect(calls.state, CallState.active);
    expect(sent(), containsAllInOrder([_answer, _audio]));
    expect(node().payloads.last, [_audio, 0, 0, 5]);
    // In order, then concealment for what never came.
    expect(harness.audio.heard.take(4), [7, 8, 9, -1]);
    expect(device().log, ['ring', 'stopRinging', 'startCall']);
    session.disconnect();
  });

  testWidgets('the caller hears ringback, then the call starts', (
    tester,
  ) async {
    await calling();

    deliver([_ringing]);
    expect(calls.state, CallState.ringingBack);
    expect(device().log, ['ringBack']);

    deliver([_answer]);
    await tester.pump();

    expect(calls.state, CallState.active);
    expect(harness.audio.capturing, isTrue);
    expect(device().log, ['ringBack', 'stopRinging', 'startCall']);
    session.disconnect();
  });

  testWidgets('decline is sent and the next offer rings again', (tester) async {
    await ringing();

    calls.decline();

    expect(sent(), contains(_decline));
    expect(calls.state, CallState.idle);
    expect(device().log.last, 'endCall');
    harness.transport.deliver(incomingFrom(peer));
    deliver([_offer]);
    expect(calls.state, CallState.ringingIn);
    session.disconnect();
  });

  testWidgets('the caller is told of a decline', (tester) async {
    await calling();

    deliver([_decline]);

    expect(calls.state, CallState.idle);
    expect(session.message, 'The call was declined.');
    session.disconnect();
  });

  testWidgets('cancel before an answer closes the link', (tester) async {
    await calling();
    deliver([_ringing]);

    calls.hangUp();

    expect(calls.state, CallState.idle);
    expect(node().hangUps, greaterThan(0));
    expect(device().log, containsAllInOrder(['ringBack', 'stopRinging']));
    // Hearing the peer again does not call it back.
    harness.transport.deliver(announceFrom(peer));
    expect(node().calls, [peerHex]);
    session.disconnect();
  });

  testWidgets('unanswered after 30 seconds ends on the caller', (tester) async {
    await calling();
    deliver([_ringing]);

    await tester.pump(const Duration(seconds: 31));

    expect(calls.state, CallState.idle);
    expect(session.message, 'No answer.');
    session.disconnect();
  });

  testWidgets('unanswered after 30 seconds stops ringing', (tester) async {
    await ringing();

    await tester.pump(const Duration(seconds: 31));

    expect(calls.state, CallState.idle);
    expect(device().log, containsAllInOrder(['ring', 'stopRinging']));
    session.disconnect();
  });

  testWidgets('a lost offer is repeated', (tester) async {
    await calling();

    await tester.pump(const Duration(seconds: 5));

    expect(count(_offer), greaterThanOrEqualTo(3));
    expect(sent(), isNot(contains(pttAsk)));
    session.disconnect();
  });

  testWidgets('a repeated offer after answering is answered again', (
    tester,
  ) async {
    await ringing();
    await calls.answer();

    deliver([_offer]);

    expect(count(_answer), 2);
    expect(calls.state, CallState.active);
    session.disconnect();
  });

  testWidgets('10 seconds of silence ends the call', (tester) async {
    await ringing();
    await calls.answer();

    await tester.pump(const Duration(seconds: 11));

    expect(calls.state, CallState.idle);
    expect(session.message, 'The call ended.');
    expect(harness.audio.capturing, isFalse);
    expect(device().log.last, 'endCall');
    session.disconnect();
  });

  testWidgets('still-there keeps a quiet call up', (tester) async {
    await ringing();
    await calls.answer();

    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 3));
      deliver([_still]);
    }

    expect(calls.state, CallState.active);
    expect(calls.duration.inSeconds, closeTo(24, 1));
    session.disconnect();
  });

  testWidgets('muted sends still-there and no audio', (tester) async {
    await ringing();
    await calls.answer();
    await tester.pump();
    calls.muted = true;

    harness.audio.speak(5);
    await tester.pump(const Duration(seconds: 3));

    expect(sent(), isNot(contains(_audio)));
    expect(sent(), contains(_still));
    session.disconnect();
  });

  testWidgets('the speaker is switched', (tester) async {
    await ringing();
    await calls.answer();

    calls.speaker = true;

    expect(device().log.last, 'speaker true');
    session.disconnect();
  });

  testWidgets('accept with no ringing is an older RMobl', (tester) async {
    await calling();

    deliver([pttAccept]);
    await tester.pump(const Duration(seconds: 11));

    expect(calls.state, CallState.idle);
    expect(session.message, 'The other device does not support calls.');
    session.disconnect();
  });

  testWidgets('accept followed by ringing is not an older RMobl', (
    tester,
  ) async {
    await calling();

    deliver([pttAccept]);
    deliver([_ringing]);
    await tester.pump(const Duration(seconds: 11));

    expect(calls.state, CallState.ringingBack);
    session.disconnect();
  });

  testWidgets('a lost link ends the call and stops the microphone', (
    tester,
  ) async {
    await ringing();
    await calls.answer();

    harness.transport.deliver(unlinked);

    expect(calls.state, CallState.idle);
    expect(session.message, 'The call ended.');
    expect(harness.audio.capturing, isFalse);
    session.disconnect();
  });

  testWidgets('losing the microphone ends the call and says why', (
    tester,
  ) async {
    await ringing();
    await calls.answer();
    await tester.pump();

    harness.audio.interrupt();
    await tester.pump();

    expect(calls.state, CallState.idle);
    expect(session.message, 'The call ended: the audio was interrupted.');
    session.disconnect();
  });

  testWidgets('disconnecting ends the call', (tester) async {
    await ringing();
    await calls.answer();

    session.disconnect();

    expect(calls.state, CallState.idle);
    expect(harness.audio.capturing, isFalse);
    expect(device().log.last, 'endCall');
  });

  testWidgets('an offer from the peer being called rings', (tester) async {
    await calling();

    deliver([_offer]);

    expect(calls.state, CallState.ringingIn);
    await tester.pump(const Duration(seconds: 31));
    expect(calls.state, CallState.idle);
    await calls.start(peerHex);
    expect(calls.state, CallState.calling);
    session.disconnect();
  });

  testWidgets('both started on one link: one answer connects both', (
    tester,
  ) async {
    await calling();
    deliver([_offer]);

    // The other side answered first.
    deliver([_answer]);
    await tester.pump();

    expect(calls.state, CallState.active);
    expect(device().log, containsAllInOrder(['ring', 'stopRinging']));
    session.disconnect();
  });

  testWidgets('a peer that opens the link while being called gets the offer', (
    tester,
  ) async {
    await connect();
    await calls.start(peerHex);

    harness.transport.deliver(incomingFrom(peer));

    expect(sent(), containsAllInOrder([pttAccept, _offer]));
    session.disconnect();
  });

  testWidgets('calling an unanswered caller keeps the link it opened', (
    tester,
  ) async {
    await connect();
    harness.transport.deliver(incomingFrom(peer));

    await calls.start(peerHex);

    expect(node().calls, isEmpty);
    expect(sent(), containsAllInOrder([pttAccept, _offer]));
    expect(session.linkedPeer, isNull);
    session.disconnect();
  });

  testWidgets('a failed first attempt leaves the link a call', (tester) async {
    await connect();
    harness.transport.deliver(announceFrom(peer));
    await calls.start(peerHex);

    harness.transport.deliver(unlinked);
    harness.transport.deliver(linked(peer));
    await tester.pump(const Duration(seconds: 3));

    expect(calls.state, CallState.calling);
    expect(sent(), contains(_offer));
    expect(sent(), isNot(contains(pttAsk)));
    expect(session.linkedPeer, isNull);
    expect(session.inCall, isFalse);
    session.disconnect();
  });

  testWidgets('answer after the caller left does nothing', (tester) async {
    await ringing();
    harness.transport.deliver(unlinked);

    await calls.answer();

    expect(calls.state, CallState.idle);
    expect(harness.audio.captures, 0);
    expect(sent(), isNot(contains(_answer)));
    session.disconnect();
  });

  testWidgets('no microphone permission: no offer', (tester) async {
    harness.audio
      ..permitted = false
      ..grants = false;
    await connect();

    await calls.start(peerHex);

    expect(calls.state, CallState.idle);
    expect(node().calls, isEmpty);
    expect(session.message, 'Microphone permission denied.');
    session.disconnect();
  });

  testWidgets('no microphone permission on answer declines', (tester) async {
    harness.audio
      ..permitted = false
      ..grants = false;
    await ringing();

    await calls.answer();

    expect(calls.state, CallState.idle);
    expect(sent(), contains(_decline));
    expect(session.message, 'Microphone permission denied.');
    session.disconnect();
  });

  testWidgets('over a radio there are no calls', (tester) async {
    await session.open(
      PttConnection(open: () async => harness.transport, radio: true),
    );

    await calls.start(peerHex);

    expect(calls.state, CallState.idle);
    expect(session.message, 'Calls need a server connection.');
    session.disconnect();
  });
}
