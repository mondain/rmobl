import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/messaging/lxmf.dart';
import 'package:rmobl/messaging/messaging.dart';
import 'package:rmobl/ptt/ptt_node.dart';
import 'package:rmobl/ptt/ptt_stamp.dart';
import 'package:rmobl/storage/app_storage.dart';

import 'messaging_fakes.dart';

void main() {
  late MemoryStorage memory;
  late FakeMessageNode node;
  late Messaging messaging;
  late List<Completer<Uint8List>> searches;
  var seconds = 0;

  Messaging create() => Messaging(
    storage: memory.storage,
    sha256: fakeDigest,
    stamp: PttStamp(memory.storage, (material) {
      searches.add(Completer());
      return searches.last.future;
    }, entry: StorageEntry.messageStamp),
    clock: () => DateTime.utc(2026, 1, 1, 12, 0, seconds++),
  );

  Future<void> connect() async {
    node = FakeMessageNode();
    messaging.connected(node, (action) => action());
    await pumpEventQueue();
  }

  /// Ticks are a quarter second apart.
  void pass(int seconds) {
    for (var i = 0; i < 4 * seconds; i++) {
      messaging.tick();
    }
  }

  List<String> texts(String address) => [
    for (final message in messaging.conversation(address)) message.text,
  ];

  MessageState state(String address) =>
      messaging.conversation(address).last.state;

  setUp(() async {
    memory = MemoryStorage();
    searches = [];
    seconds = 0;
    messaging = create();
    await messaging.load();
  });

  test('starts receiving on connection, under the app\'s name', () async {
    expect(messaging.connectedNow, isFalse);
    await connect();

    expect(messaging.connectedNow, isTrue);
    expect(messaging.ownAddress, ownAddress);
    expect(node.appData, [
      0x94,
      0xc4,
      5,
      ...utf8.encode('RMobl'),
      0xc0,
      0x91,
      0,
      0xc0,
    ]);
    expect(node.messageAnnounces, 1);
  });

  test('knows the address of a peer it has heard', () async {
    expect(messaging.addressOf(sam), isNull);
    await connect();
    node.heard[sam] = alex;

    expect(messaging.addressOf(sam), alex);
    expect(messaging.addressOf(ownAddress), isNull);
  });

  test('announces again once a stamp is found, and keeps it', () async {
    await connect();
    searches.single.complete(Uint8List.fromList([0x0a, 1]));
    await pumpEventQueue();

    expect(node.messageStamp, [0x0a, 1]);
    expect(node.messageAnnounces, 2);

    messaging.disconnected();
    await connect();
    expect(searches, hasLength(1));
    expect(node.messageStamp, [0x0a, 1]);
    expect(node.messageAnnounces, 1);
  });

  test('sends a signed message and notes its delivery', () async {
    await connect();
    messaging.send(alex, '  hello  ');

    expect(state(alex), MessageState.sending);
    final sent = ReceivedLxmf.decode(
      node.sentMessages.single,
      sha256: fakeDigest,
    );
    expect(sent.message.destination, bytesOf(alex));
    expect(sent.message.source, bytesOf(ownAddress));
    expect(sent.message.content, 'hello');

    messaging.handle(const PttDelivery(1, delivered: true));
    expect(state(alex), MessageState.delivered);
  });

  test('sends one message at a time, in order', () async {
    await connect();
    messaging
      ..send(alex, 'one')
      ..send(sam, 'two');
    expect(node.sentMessages, hasLength(1));

    messaging.handle(const PttDelivery(1, delivered: false));

    expect(state(alex), MessageState.failed);
    expect(node.sentMessages, hasLength(2));
    expect(state(sam), MessageState.sending);
  });

  test('keeps trying while there is no path, then gives up', () async {
    await connect();
    node.canSend = false;
    messaging.send(alex, 'hello');
    pass(10);
    expect(state(alex), MessageState.sending);

    node.canSend = true;
    pass(5);
    expect(node.sentMessages, hasLength(1));

    node.canSend = false;
    messaging.handle(const PttDelivery(1, delivered: true));
    messaging.send(alex, 'again');
    pass(40);
    expect(state(alex), MessageState.failed);
    node.canSend = true;
    pass(10);
    expect(node.sentMessages, hasLength(1));
  });

  test('fails what is unsent without a connection, or losing it', () async {
    messaging.send(alex, 'offline');
    expect(state(alex), MessageState.failed);

    await connect();
    messaging.send(alex, 'on the way');
    messaging.disconnected();

    expect(state(alex), MessageState.failed);
    expect(messaging.connectedNow, isFalse);
    // The identity, and with it the address, can change before the next one.
    expect(messaging.ownAddress, isNull);
  });

  test('ignores an empty message and one too long to send', () async {
    await connect();
    messaging
      ..send(alex, '   ')
      ..send(alex, 'x' * (Messaging.maxText + 1));

    expect(messaging.conversation(alex), isEmpty);
  });

  test('keeps what arrives and counts it unread until seen', () async {
    await connect();
    messaging
      ..handle(arrival(alex, text: 'one'))
      ..handle(arrival(alex, text: 'two', title: 'Subject', second: 1))
      ..handle(arrival(sam, text: 'three'));

    expect(texts(alex), ['one', 'Subject\ntwo']);
    expect(state(alex), MessageState.received);
    expect(messaging.addresses, [sam, alex]);
    expect(messaging.unread(alex), 2);
    expect(messaging.totalUnread, 3);

    messaging.show(alex);
    expect(messaging.unread(alex), 0);
    messaging.handle(arrival(alex, text: 'four', second: 2));
    expect(messaging.unread(alex), 0);

    messaging.show(null);
    messaging.handle(arrival(alex, text: 'five', second: 3));
    expect(messaging.unread(alex), 1);
  });

  test('keeps a message once, however often it arrives', () async {
    await connect();
    messaging
      ..handle(arrival(alex))
      ..handle(arrival(alex));

    expect(texts(alex), ['hi']);
  });

  test('drops forgeries and what is not for this device', () async {
    await connect();
    messaging
      ..handle(PttMessage(Uint8List.fromList([1, 2, 3])))
      ..handle(arrival(alex, to: sam))
      // Telemetry alone, with nothing to read.
      ..handle(arrival(alex, text: ''));
    node.check = SenderCheck.forged;
    messaging.handle(arrival(alex));

    expect(messaging.addresses, isEmpty);
  });

  test('waits for an unknown sender\'s key before showing', () async {
    await connect();
    node.check = SenderCheck.unknown;
    messaging.handle(arrival(alex));
    expect(messaging.addresses, isEmpty);

    node.check = SenderCheck.genuine;
    pass(2);

    expect(texts(alex), ['hi']);
    expect(messaging.conversation(alex).single.verified, isTrue);
  });

  test('shows as unverified what cannot be checked', () async {
    await connect();
    node.check = SenderCheck.unknown;
    messaging.handle(arrival(alex));
    pass(15);

    expect(messaging.conversation(alex).single.verified, isFalse);

    // Nothing held is lost when the connection goes.
    messaging.handle(arrival(sam));
    messaging.disconnected();
    expect(messaging.conversation(sam).single.verified, isFalse);
  });

  test('history survives reopening, and can be deleted', () async {
    await connect();
    messaging
      ..handle(arrival(alex))
      ..send(sam, 'on the way');
    await pumpEventQueue();

    final reopened = create();
    await reopened.load();
    expect(reopened.addresses, [sam, alex]);
    expect(reopened.unread(alex), 1);
    // What was on its way when the app closed never got there.
    expect(reopened.conversation(sam).single.state, MessageState.failed);

    await reopened.delete(alex);
    final again = create();
    await again.load();
    expect(again.addresses, [sam]);
  });

  test('does not write over a history it has not read yet', () async {
    await connect();
    messaging.handle(arrival(alex, text: 'old'));
    await pumpEventQueue();

    final reopened = create();
    final loading = reopened.load();
    reopened
      ..connected(FakeMessageNode(), (action) => action())
      ..handle(arrival(sam, text: 'new'));
    await loading;
    await pumpEventQueue();

    final again = create();
    await again.load();
    expect(again.addresses, [sam, alex]);
  });

  test('starts empty when the history cannot be read', () async {
    memory.stored[StorageEntry.messages] = 'not json';
    final reopened = create();
    await reopened.load();

    expect(reopened.addresses, isEmpty);
    // Nothing is written until there is something new to keep.
    reopened.disconnected();
    await pumpEventQueue();
    expect(memory.stored[StorageEntry.messages], 'not json');
  });

  test('keeps only the newest of a long history', () async {
    await connect();
    for (var i = 0; i <= Messaging.maxPerConversation; i++) {
      messaging.handle(arrival(alex, text: '$i'));
    }

    expect(texts(alex), hasLength(Messaging.maxPerConversation));
    expect(texts(alex).first, '1');
  });
}
