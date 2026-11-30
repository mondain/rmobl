import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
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
}
