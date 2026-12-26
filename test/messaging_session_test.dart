import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/messaging/deflate.dart';
import 'package:rmobl/messaging/messaging.dart';
import 'package:rmobl/ptt/ptt_node.dart';
import 'package:rmobl/ptt/ptt_session.dart';

import 'messaging_fakes.dart';
import 'ptt_fakes.dart';

void main() {
  late FakeMessageNode node;
  late Messaging messaging;
  late PttHarness harness;
  late PttSession session;

  void create() {
    node = FakeMessageNode();
    messaging = Messaging(
      storage: MemoryStorage().storage,
      sha256: fakeDigest,
      compression: deflate,
    );
    harness = PttHarness(node: node, messaging: messaging);
    session = harness.session;
  }

  Future<void> connect() async {
    await session.connect('hub', '4242');
    await pumpEventQueue();
  }

  /// The node reports [event], and the session hears it.
  void report(PttEvent event) {
    node.report(event);
    session.run((_) {});
  }

  test('messaging runs while the session is connected', () async {
    create();
    expect(messaging.connectedNow, isFalse);
    await connect();

    expect(messaging.connectedNow, isTrue);
    expect(node.messageAnnounces, 1);

    session.disconnect();
    expect(messaging.connectedNow, isFalse);
    session.dispose();
  });

  test('messages go out and come in over the connection', () async {
    create();
    await connect();

    messaging.send(alex, 'hello');
    expect(harness.transport.sentText, contains('message'));

    report(const PttDelivery(1, delivered: true));
    report(arrival(alex, text: 'hi back'));

    expect(
      [for (final m in messaging.conversation(alex)) (m.text, m.state)],
      [('hello', MessageState.delivered), ('hi back', MessageState.received)],
    );
    session.dispose();
  });

  testWidgets('a message is tried again as time passes', (tester) async {
    create();
    await session.connect('hub', '4242');
    await tester.pump();
    node.canSend = false;
    messaging.send(alex, 'hello');
    node.canSend = true;
    expect(node.sentMessages, isEmpty);

    await tester.pump(const Duration(seconds: 6));

    expect(node.sentMessages, hasLength(1));
    session.dispose();
  });
}
