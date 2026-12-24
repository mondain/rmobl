import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/ptt/identity_text.dart';
import 'package:rmobl/ptt/ptt_node.dart';
import 'package:rmobl/ptt/ptt_session.dart';

import 'ptt_fakes.dart';

void main() {
  late PttHarness harness;
  late FakePttNode node;
  late FakeTransport transport;
  late StreamingAudio audio;
  late PttSession session;

  setUp(() {
    harness = PttHarness();
    node = harness.node;
    transport = harness.transport;
    audio = harness.audio;
    session = harness.session;
  });
  tearDown(() => session.dispose());

  Future<void> connect() => session.connect('hub', '4242');

  /// Connected, with a link to [peer] that it has accepted.
  Future<void> link() async {
    await connect();
    transport.deliver(announceFrom(peer));
    session.select(peerHex);
    transport.deliver(linked(peer));
    transport.deliver(payload([pttAccept]));
  }

  /// Connected, with [peer] calling and not yet answered.
  Future<void> ring() async {
    await connect();
    transport.deliver(incomingFrom(peer));
    node.payloads.clear();
  }

  test('connecting announces and shows the local destination', () async {
    await connect();

    expect(session.state, PttState.connected);
    expect(session.destination, localHex);
    expect(transport.sentText, ['announce']);
    expect(harness.address, 'hub:4242');
  });

  test('an unusable address does not connect', () async {
    await session.connect('hub', '0');

    expect(session.state, PttState.disconnected);
    expect(session.message, 'Enter a host and a port from 1 to 65535.');
    expect(harness.address, isNull);
  });

  test('lists peers and answers each new one with an announce once', () async {
    await connect();
    transport.sent.clear();

    transport.deliver(announceFrom(peer));
    transport.deliver(announceFrom(peer));

    expect(session.peers, [peerHex]);
    expect(transport.sentText, ['here']);
  });

  // A restarted peer keeps its destination, but has forgotten this one.
  testWidgets('answers a known peer that announces again later', (
    tester,
  ) async {
    await connect();
    transport.deliver(announceFrom(peer));
    transport.sent.clear();

    await tester.pump(const Duration(seconds: 5));
    transport.deliver(announceFrom(peer));
    expect(transport.sentText, isEmpty);

    await tester.pump(const Duration(seconds: 6));
    transport.deliver(announceFrom(peer));
    transport.deliver(announceFrom(peer));

    expect(transport.sentText, ['here']);
    expect(session.peers, [peerHex]);
    session.disconnect();
  });

  test('selecting a heard peer opens a link', () async {
    await connect();
    transport.deliver(announceFrom(peer));

    session.select(peerHex);

    expect(node.calls, [peerHex]);
    expect(session.linkedPeer, isNull);
    transport.deliver(linked(peer));
    expect(session.linkedPeer, isNull);
    expect(session.message, 'Waiting for the peer to accept.');

    transport.deliver(payload([pttAccept]));
    expect(session.linkedPeer, peerHex);
    expect(session.message, 'Ready to talk');
  });

  test('a peer not yet heard is called when it announces', () async {
    await connect();
    node.reachable = false;
    session.select(peerHex);
    expect(session.message, 'Waiting for the destination to announce.');

    node.reachable = true;
    transport.deliver(announceFrom(peer));

    expect(node.calls, [peerHex, peerHex]);
  });

  test('an incoming caller waits for approval', () async {
    await connect();

    transport.deliver(incomingFrom(peer));

    expect(session.caller, peerHex);
    expect(session.linkedPeer, isNull);
    expect(session.message, 'Accept or decline the caller.');
    expect(node.payloads, isEmpty);
  });

  test('an unapproved caller is not heard and cannot be talked to', () async {
    await ring();

    transport.deliver(payload([pttAudio, 3]));
    await session.startTalking();

    expect(audio.started, 0);
    expect(audio.heard, isEmpty);
    expect(audio.captures, 0);
  });

  test('a caller cannot accept itself', () async {
    await ring();

    transport.deliver(payload([pttAccept]));

    expect(session.linkedPeer, isNull);
    expect(session.caller, peerHex);
  });

  test('accepting tells the caller and opens the audio', () async {
    await ring();

    session.accept(peerHex);

    expect(node.payloads, [
      [pttAccept],
    ]);
    expect(session.caller, isNull);
    expect(session.linkedPeer, peerHex);
    transport.deliver(payload([pttAudio, 3]));
    expect(audio.heard, [3]);
  });

  test('an answer for someone other than the caller does nothing', () async {
    await ring();

    session.accept('33' * 16);
    session.decline('33' * 16);

    expect(session.caller, peerHex);
    expect(node.hangUps, 0);
  });

  test('declining hangs up, and that caller is not offered again', () async {
    await ring();

    session.decline(peerHex);

    expect(node.hangUps, 1);
    expect(session.caller, isNull);
    expect(session.message, 'Declined the caller.');

    transport.deliver(incomingFrom(peer));

    expect(node.hangUps, 2);
    expect(session.caller, isNull);
  });

  test('selecting a declined caller allows it again', () async {
    await ring();
    session.decline(peerHex);

    session.select(peerHex);
    transport.deliver(incomingFrom(peer));

    expect(session.linkedPeer, peerHex);
  });

  test('selecting the caller accepts it without a new call', () async {
    await ring();

    session.select(peerHex);

    expect(node.calls, isEmpty);
    expect(session.linkedPeer, peerHex);
  });

  test('an accepted caller is not asked again until disconnect', () async {
    await ring();
    session.accept(peerHex);
    transport.deliver(unlinked);
    node.payloads.clear();

    transport.deliver(incomingFrom(peer));
    expect(session.linkedPeer, peerHex);
    expect(node.payloads, [
      [pttAccept],
    ]);

    session.disconnect();
    await connect();
    transport.deliver(incomingFrom(peer));
    expect(session.caller, peerHex);
  });

  test('a peer that was chosen can call back without approval', () async {
    await link();
    transport.deliver(unlinked);

    transport.deliver(incomingFrom(peer));

    expect(session.linkedPeer, peerHex);
    expect(session.caller, isNull);
  });

  test('a caller that hangs up first is withdrawn', () async {
    await ring();

    transport.deliver(unlinked);

    expect(session.caller, isNull);
    expect(session.message, 'The caller hung up.');
  });

  testWidgets('an unanswered caller is dropped but may ring again', (
    tester,
  ) async {
    await ring();

    await tester.pump(const Duration(seconds: 29));
    expect(session.caller, peerHex);
    await tester.pump(const Duration(seconds: 2));

    expect(node.hangUps, 1);
    expect(session.caller, isNull);
    expect(session.message, 'Missed a caller.');
    transport.deliver(incomingFrom(peer));
    expect(session.caller, peerHex);
    session.disconnect();
  });

  testWidgets('keeps asking until the peer answers', (tester) async {
    await connect();
    transport.deliver(announceFrom(peer));
    session.select(peerHex);
    transport.deliver(linked(peer));
    node.payloads.clear();

    await tester.pump(const Duration(seconds: 5));
    expect(node.payloads, [
      [pttAsk],
      [pttAsk],
    ]);
    transport.deliver(payload([pttAccept]));
    await tester.pump(const Duration(seconds: 5));

    expect(node.payloads, hasLength(2));
    session.disconnect();
  });

  test('an accepted caller that asks is told again', () async {
    await ring();
    transport.deliver(payload([pttAsk]));
    expect(node.payloads, isEmpty);
    session.accept(peerHex);
    node.payloads.clear();

    transport.deliver(payload([pttAsk]));

    expect(node.payloads, [
      [pttAccept],
    ]);
  });

  test('a call that is not accepted is not retried by itself', () async {
    await connect();
    transport.deliver(announceFrom(peer));
    session.select(peerHex);
    transport.deliver(linked(peer));

    transport.deliver(unlinked);
    transport.deliver(announceFrom(peer));

    expect(node.calls, [peerHex]);
    expect(session.message, 'The peer did not accept.');
    session.select(peerHex);
    expect(node.calls, [peerHex, peerHex]);
  });

  test('talking sends encoded frames and then an end marker', () async {
    await link();
    transport.sent.clear();

    await session.startTalking();
    expect(session.talking, isTrue);
    audio.speak(7);
    audio.speak(8);
    session.stopTalking();

    expect(node.payloads, [
      [pttAudio, 7],
      [pttAudio, 8],
      [pttEnd],
    ]);
    expect(session.talking, isFalse);
    expect(audio.capturing, isFalse);
  });

  test('talking needs a linked peer', () async {
    await connect();

    await session.startTalking();

    expect(session.talking, isFalse);
    expect(audio.captures, 0);
  });

  test('asking for the microphone does not start it', () async {
    await link();
    audio.permitted = false;

    await session.startTalking();

    expect(audio.captures, 0);
    expect(session.message, 'Microphone allowed. Hold to talk again.');
  });

  test('releasing before the permission check leaves the mic off', () async {
    await link();

    final starting = session.startTalking();
    session.stopTalking();
    await starting;

    expect(session.talking, isFalse);
    expect(audio.captures, 0);
  });

  test('plays what the peer says until its end marker', () async {
    await link();

    transport.deliver(payload([pttAudio, 3]));
    expect(session.receiving, isTrue);
    transport.deliver(payload([pttAudio, 4]));
    transport.deliver(payload([pttEnd]));

    expect(audio.heard, [3, 4]);
    expect(audio.finished, 1);
    expect(session.receiving, isFalse);
  });

  test('cannot talk over the peer', () async {
    await link();
    transport.deliver(payload([pttAudio, 3]));

    await session.startTalking();

    expect(session.talking, isFalse);
    expect(audio.captures, 0);
  });

  test('ignores the peer while talking', () async {
    await link();
    await session.startTalking();

    transport.deliver(payload([pttAudio, 3]));

    expect(session.receiving, isFalse);
    expect(audio.started, 0);
  });

  testWidgets('silence ends a transmission whose end marker is lost', (
    tester,
  ) async {
    await link();
    transport.deliver(payload([pttAudio, 3]));

    await tester.pump(const Duration(milliseconds: 400));
    expect(session.receiving, isTrue);
    await tester.pump(const Duration(milliseconds: 200));

    expect(session.receiving, isFalse);
    expect(audio.finished, 1);
    session.disconnect();
  });

  testWidgets('ticks the node while connected', (tester) async {
    await connect();
    await tester.pump(const Duration(seconds: 1));
    final ticks = node.ticks;
    expect(ticks, greaterThan(0));

    session.disconnect();
    await tester.pump(const Duration(seconds: 1));

    expect(node.ticks, ticks);
  });

  test('losing the link stops the microphone', () async {
    await link();
    await session.startTalking();

    transport.deliver(unlinked);

    expect(session.talking, isFalse);
    expect(audio.capturing, isFalse);
    expect(session.linkedPeer, isNull);
    expect(session.message, 'The link to the peer closed.');
  });

  test('disconnecting hangs up and releases everything', () async {
    await link();
    await session.startTalking();
    transport.sent.clear();

    session.disconnect();

    expect(transport.sentText, ['payload', 'leaving', 'hangup']);
    expect(transport.closed, isTrue);
    expect(node.closed, isTrue);
    expect(audio.capturing, isFalse);
    expect(session.state, PttState.disconnected);
    expect(session.peers, isEmpty);
    expect(session.linkedPeer, isNull);
  });

  test('a dropped connection is reported', () async {
    await link();

    await transport.incoming.close();
    await pumpEventQueue();

    expect(session.state, PttState.disconnected);
    expect(session.message, 'The connection closed.');
    expect(node.closed, isTrue);
  });

  test('connects with the saved identity', () async {
    await connect();

    expect(harness.usedIdentity, harness.identity);
  });

  test('does not connect without the saved identity', () async {
    harness.store.failing = true;

    await connect();

    expect(session.state, PttState.disconnected);
    expect(session.message, "Could not load this device's identity.");
    expect(harness.address, isNull);
  });

  test('a trusted caller is accepted without asking', () async {
    session.trust({peerHex});
    await connect();

    transport.deliver(incomingFrom(peer));

    expect(session.caller, isNull);
    expect(session.linkedPeer, peerHex);
    expect(node.payloads, [
      [pttAccept],
    ]);
  });

  test('trusting the caller that is waiting accepts it', () async {
    await ring();

    session.trust({peerHex});

    expect(session.linkedPeer, peerHex);
  });

  test('a caller no longer trusted is asked about again', () async {
    session.trust({peerHex});
    await connect();
    transport.deliver(incomingFrom(peer));
    transport.deliver(unlinked);

    session.trust({});
    transport.deliver(incomingFrom(peer));

    expect(session.caller, peerHex);
  });

  test('trusting a declined caller lets it in', () async {
    await ring();
    session.decline(peerHex);

    session.trust({peerHex});
    transport.deliver(incomingFrom(peer));

    expect(session.linkedPeer, peerHex);
  });

  test('exports the identity as text, creating it if need be', () async {
    harness.store.saved = null;

    final exported = await session.exportIdentity();

    expect(decodeIdentity(exported), harness.store.saved);
  });

  test('copies an export through the secret store', () async {
    await session.copyIdentity('SECRET');

    expect(harness.store.copied, 'SECRET');
  });

  test('connects with an imported identity', () async {
    final imported = Uint8List(64)..fillRange(0, 8, 5);

    await session.importIdentity(imported);
    expect(session.message, 'Identity imported.');
    await connect();

    expect(harness.usedIdentity, imported);
  });

  test('does not replace the identity while connected', () async {
    await connect();

    await expectLater(session.importIdentity(Uint8List(64)), throwsStateError);

    expect(harness.store.saved, harness.identity);
  });

  test('disconnecting tells listed peers, linked or not', () async {
    await connect();
    transport.deliver(announceFrom(peer));
    transport.deliver(announceFrom(0x33));
    node.told.clear();

    session.disconnect();

    expect(node.told, [
      (peer, PttPresence.leaving),
      (0x33, PttPresence.leaving),
    ]);
  });

  test('disconnecting tells a caller that was never listed', () async {
    await ring();
    session.accept(peerHex);

    session.disconnect();

    expect(node.told, [(peer, PttPresence.leaving)]);
  });

  test('a peer that says it is there is listed, not answered', () async {
    await connect();
    transport.sent.clear();

    transport.deliver(hereFrom(peer));

    expect(session.peers, [peerHex]);
    expect(transport.sentText, isEmpty);
  });

  test('a peer that leaves is removed', () async {
    await connect();
    transport.deliver(announceFrom(peer));

    transport.deliver(leavingFrom(peer));

    expect(session.peers, isEmpty);
    expect(session.message, 'Connected. Choose a peer.');
  });

  test('leaving ends the link and says who left', () async {
    session.contactNames = {peerHex: 'Ada'};
    await link();
    await session.startTalking();

    // The link's own close was lost.
    transport.deliver(leavingFrom(peer));

    expect(node.hangUps, 1);
    expect(session.linkedPeer, isNull);
    expect(session.talking, isFalse);
    expect(
      session.message,
      'Ada disconnected. When it returns, choose it to call again.',
    );
  });

  test('says who left when the link closed first', () async {
    await link();
    transport.deliver(unlinked);

    transport.deliver(leavingFrom(peer));

    expect(
      session.message,
      'The peer disconnected. When it returns, choose it to call again.',
    );
  });

  test('a caller that leaves is withdrawn', () async {
    await ring();

    transport.deliver(leavingFrom(peer));

    expect(session.caller, isNull);
    expect(
      session.message,
      'The peer disconnected. When it returns, choose it to call again.',
    );
  });

  test('a peer that left is not called again by itself', () async {
    await link();
    transport.deliver(leavingFrom(peer));
    node.calls.clear();

    transport.deliver(announceFrom(peer));

    expect(node.calls, isEmpty);
    session.select(peerHex);
    expect(node.calls, [peerHex]);
  });

  test('a link that closed is not reopened by the next announce', () async {
    await link();
    transport.deliver(unlinked);
    node.calls.clear();

    transport.deliver(hereFrom(peer));

    expect(node.calls, isEmpty);
  });

  testWidgets('keeps telling listed peers it is there', (tester) async {
    await connect();
    transport.deliver(announceFrom(peer));
    node.told.clear();

    await tester.pump(const Duration(seconds: 29));
    expect(node.told, isEmpty);
    await tester.pump(const Duration(seconds: 32));

    expect(node.told, [(peer, PttPresence.here), (peer, PttPresence.here)]);
    session.disconnect();
  });

  testWidgets('forgets a peer that falls silent', (tester) async {
    await connect();
    transport.deliver(announceFrom(peer));

    await tester.pump(const Duration(seconds: 90));
    transport.deliver(hereFrom(peer));
    await tester.pump(const Duration(seconds: 90));
    expect(session.peers, [peerHex]);
    await tester.pump(const Duration(seconds: 15));

    expect(session.peers, isEmpty);
    session.disconnect();
  });

  testWidgets('ends a link to a peer that falls silent', (tester) async {
    session.contactNames = {peerHex: 'Ada'};
    await link();

    await tester.pump(const Duration(seconds: 105));

    expect(node.hangUps, 1);
    expect(session.linkedPeer, isNull);
    expect(
      session.message,
      'Ada is no longer reachable. When it returns, choose it to call again.',
    );
    session.disconnect();
  });

  testWidgets('audio from the linked peer shows it is still there', (
    tester,
  ) async {
    await link();

    await tester.pump(const Duration(seconds: 90));
    transport.deliver(payload([pttAudio, 3]));
    await tester.pump(const Duration(seconds: 90));

    expect(session.linkedPeer, peerHex);
    session.disconnect();
  });

  group('hanging up', () {
    test('does not call the peer back when it is heard again', () async {
      await link();
      final calls = node.calls.length;

      session.hangUp();
      transport.deliver(announceFrom(peer));

      expect(node.calls, hasLength(calls));
      expect(session.linkedPeer, isNull);
      expect(session.state, PttState.connected);
    });

    test('gives up on a call not yet answered', () async {
      await connect();
      transport.deliver(announceFrom(peer));
      session.select(peerHex);
      final calls = node.calls.length;
      expect(session.inCall, isTrue);

      session.hangUp();
      transport.deliver(announceFrom(peer));

      expect(node.calls, hasLength(calls));
      expect(session.inCall, isFalse);
    });

    test('lets the peer be chosen and called again', () async {
      await link();
      final calls = node.calls.length;
      session.hangUp();

      session.select(peerHex);

      expect(node.calls, hasLength(calls + 1));
    });
  });
}
