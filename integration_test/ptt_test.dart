import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rmobl/messaging/compact.dart';
import 'package:rmobl/messaging/deflate.dart';
import 'package:rmobl/native/ptt_node.dart';
import 'package:rmobl/ptt/ptt_node.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('two nodes link and exchange payloads', () {
    final alice = NativePttNode(NativePttNode.newIdentity());
    final bob = NativePttNode(NativePttNode.newIdentity());
    addTearDown(alice.close);
    addTearDown(bob.close);
    final events = {alice: <PttEvent>[], bob: <PttEvent>[]};

    // Join the two directly, as a single network hop.
    void drain() {
      var moved = true;
      while (moved) {
        moved = false;
        for (final (from, to) in [(alice, bob), (bob, alice)]) {
          for (var e = from.next(); e != null; e = from.next()) {
            moved = true;
            if (e is PttSend) {
              to.input(e.packet);
            } else {
              events[from]!.add(e);
            }
          }
        }
      }
    }

    expect(alice.destination, hasLength(16));
    expect(alice.destination, isNot(bob.destination));
    expect(alice.call(bob.destination), isFalse);

    // An announce is queued and leaves on the next tick.
    bob.announce();
    bob.tick();
    drain();
    expect(
      events[alice]!.whereType<PttPeer>().single.destination,
      bob.destination,
    );

    expect(alice.call(bob.destination), isTrue);
    drain();
    expect(
      events[bob]!.whereType<PttIncoming>().single.destination,
      alice.destination,
    );

    expect(alice.tell(bob.destination, PttPresence.leaving), isTrue);
    drain();
    expect(
      events[bob]!.whereType<PttPeer>().last.presence,
      PttPresence.leaving,
    );

    expect(alice.send(Uint8List.fromList([1, 2, 3])), isTrue);
    drain();
    expect(events[bob]!.whereType<PttPayload>().single.data, [1, 2, 3]);

    alice.tick();
    alice.hangUp();
    drain();
    expect(events[bob]!.whereType<PttUnlinked>(), hasLength(1));
    expect(bob.send(Uint8List.fromList([1])), isFalse);
  });

  test('two nodes exchange rmobl.pm messages', () async {
    final alice = NativePttNode(NativePttNode.newIdentity());
    final bob = NativePttNode(NativePttNode.newIdentity());
    addTearDown(alice.close);
    addTearDown(bob.close);
    final events = {alice: <PttEvent>[], bob: <PttEvent>[]};

    Future<void> run() async {
      // A link takes several turns, each needing time to pass.
      for (var turn = 0; turn < 40; turn++) {
        for (final (from, to) in [(alice, bob), (bob, alice)]) {
          from.tick();
          for (var e = from.next(); e != null; e = from.next()) {
            if (e is PttSend) {
              to.input(e.packet);
            } else {
              events[from]!.add(e);
            }
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    for (final node in [alice, bob]) {
      expect(node.startMessaging(Uint8List(0)), isTrue);
      node
        ..announceMessaging()
        ..announceCompact();
    }
    await run();
    expect(alice.compactDestination, isNot(alice.messageDestination));
    expect(
      alice.compactAddressOf(bob.messageDestination),
      bob.compactDestination,
    );

    final random = Random(1);
    for (final (text, kind) in [
      ('see you tomorrow', MessageKind.compactSigned),
      // Too random to shrink into one packet.
      (
        String.fromCharCodes(
          Iterable.generate(900, (_) => 33 + random.nextInt(94)),
        ),
        MessageKind.compactIdentified,
      ),
    ]) {
      events[alice]!.clear();
      events[bob]!.clear();
      final body = CompactBody(number: 1, text: text).encode(deflate);
      final id = alice.sendCompact(
        signCompact(
          recipient: bob.compactDestination,
          sender: alice.messageDestination,
          body: body,
          sign: alice.signMessage,
        ),
      );
      expect(id, isNotNull);
      await run();

      final received = events[bob]!.whereType<PttMessage>().single;
      expect(received.kind, kind);
      expect(received.data.sublist(0, 16), alice.messageDestination);
      final signed = kind == MessageKind.compactSigned;
      final content = received.data.sublist(signed ? 80 : 16);
      expect(CompactBody.decode(content, deflate).text, text);
      if (signed) {
        expect(
          bob.checkSender(
            alice.messageDestination,
            compactSigned(
              bob.compactDestination,
              alice.messageDestination,
              content,
            ),
            received.data.sublist(16, 80),
          ),
          SenderCheck.genuine,
        );
      }
      final delivery = events[alice]!.whereType<PttDelivery>().single;
      expect(delivery.id, id);
      expect(delivery.delivered, isTrue);
    }
  });
}
