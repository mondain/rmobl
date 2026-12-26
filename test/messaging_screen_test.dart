import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/contacts/contact.dart';
import 'package:rmobl/main.dart';
import 'package:rmobl/messaging/deflate.dart';
import 'package:rmobl/messaging/messaging.dart';
import 'package:rmobl/ptt/identity_dialogs.dart';
import 'package:rmobl/ptt/identity_text.dart';
import 'package:rmobl/ptt/ptt_node.dart';
import 'package:rmobl/storage/app_storage.dart';

import 'messaging_fakes.dart';
import 'ptt_fakes.dart';

void main() {
  late FakeMessageNode node;
  late Messaging messaging;
  late PttHarness harness;
  late MemoryContactsStore contacts;

  setUp(() {
    node = FakeMessageNode();
    messaging = Messaging(
      storage: MemoryStorage().storage,
      sha256: fakeDigest,
      compression: deflate,
    );
    harness = PttHarness(node: node, messaging: messaging);
    contacts = MemoryContactsStore();
  });

  Future<void> start(WidgetTester tester, {bool connect = true}) async {
    await tester.pumpWidget(
      RmoblApp(
        contactsStore: contacts,
        storage: AppStorage(read: (_) async => null, write: (_, _) async {}),
        createPtt: () => harness.session,
        nativeCheck: () async => null,
      ),
    );
    await tester.pump();
    if (connect) {
      await harness.session.connect('hub', '4242');
      await tester.pump();
    }
  }

  /// Ends the connection, whose timers would outlive the test.
  Future<void> finish(WidgetTester tester) async {
    harness.session.disconnect();
    await tester.pumpWidget(const SizedBox());
  }

  Future<void> report(WidgetTester tester, PttEvent event) async {
    node.report(event);
    harness.session.run((_) {});
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String tooltip) async {
    await tester.tap(find.byTooltip(tooltip));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('write to a contact and see it delivered', (tester) async {
    contacts.contacts = [Contact(name: 'Alex', messageAddress: alex)];
    await start(tester);
    await open(tester, 'Contacts');
    await open(tester, 'Message Alex');

    await tester.enterText(find.byType(TextField), 'hello there');
    await tester.pump();
    await open(tester, 'Send');

    expect(find.text('hello there'), findsOneWidget);
    expect(find.textContaining('Sending'), findsOneWidget);
    expect(node.sentMessages, hasLength(1));

    await report(tester, const PttDelivery(1, delivered: true));
    expect(find.textContaining('Delivered'), findsOneWidget);
    await report(tester, arrival(alex, text: 'hi back'));
    expect(find.text('hi back'), findsOneWidget);
    expect(messaging.totalUnread, 0);
    await finish(tester);
  });

  testWidgets('nothing can be sent without a connection', (tester) async {
    contacts.contacts = [Contact(name: 'Alex', messageAddress: alex)];
    await start(tester, connect: false);
    await open(tester, 'Contacts');
    await open(tester, 'Message Alex');
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump();

    expect(find.textContaining('Connect to send'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.send))
          .onPressed,
      isNull,
    );
    await finish(tester);
  });

  testWidgets('unread messages are counted until read', (tester) async {
    contacts.contacts = [Contact(name: 'Alex', messageAddress: alex)];
    await start(tester);
    await report(tester, arrival(alex, text: 'one'));
    await report(tester, arrival(alex, text: 'two', second: 1));

    expect(find.widgetWithText(Badge, '2'), findsOneWidget);
    await open(tester, 'Messages');
    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('two'), findsOneWidget);
    expect(find.text('Not in your contacts'), findsNothing);
    await tap(tester, 'Alex');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.widgetWithText(Badge, '2'), findsNothing);
    await finish(tester);
  });

  testWidgets('a stranger is listed apart and can be saved', (tester) async {
    await start(tester);
    node.check = SenderCheck.genuine;
    await report(tester, arrival(sam, text: 'who is this'));
    await open(tester, 'Messages');

    expect(find.text('Not in your contacts'), findsOneWidget);
    expect(find.textContaining(ownAddress), findsOneWidget);
    await open(tester, 'Manage $sam');
    await tap(tester, 'Save contact');
    await tester.enterText(find.byType(TextField), 'Sam');
    await tap(tester, 'Save');

    expect(contacts.contacts.single.messageAddress, sam);
    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('Not in your contacts'), findsNothing);
    await finish(tester);
  });

  testWidgets('a conversation can be deleted', (tester) async {
    await start(tester);
    await report(tester, arrival(sam, text: 'spam'));
    await open(tester, 'Messages');
    await open(tester, 'Manage $sam');
    await tap(tester, 'Delete conversation');
    await tap(tester, 'Delete');

    expect(messaging.addresses, isEmpty);
    expect(find.text('No messages yet'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('says when a sender could not be verified', (tester) async {
    contacts.contacts = [Contact(name: 'Alex', messageAddress: alex)];
    await start(tester);
    node.check = SenderCheck.unknown;
    node.report(arrival(alex, text: 'maybe'));
    harness.session.run((_) {});
    await tester.pump(const Duration(seconds: 11));
    await open(tester, 'Messages');
    await tap(tester, 'Alex');

    expect(find.textContaining('Sender not verified'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a heard contact gets its messaging address', (tester) async {
    contacts.contacts = [Contact(name: 'Alex', destination: peerHex)];
    node.heard[peerHex] = alex;
    await start(tester);
    harness.transport.deliver(announceFrom(peer));
    await tester.pumpAndSettle();

    expect(contacts.contacts.single.messageAddress, alex);
    expect(contacts.contacts.single.destination, peerHex);
    await finish(tester);
  });

  testWidgets('learning an address never replaces another contact', (
    tester,
  ) async {
    contacts.contacts = [
      Contact(name: 'Alexandra', messageAddress: alex),
      Contact(name: 'Alex', destination: peerHex),
    ];
    node.heard[peerHex] = alex;
    await start(tester);
    harness.transport.deliver(announceFrom(peer));
    await tester.pumpAndSettle();
    await open(tester, 'Contacts');
    await open(tester, 'Message Alex');

    expect(find.byIcon(Icons.send), findsOneWidget);
    expect(
      [for (final c in contacts.contacts) (c.name, c.messageAddress)],
      [('Alexandra', alex), ('Alex', null)],
    );
    await finish(tester);
  });

  testWidgets('a contact not heard yet cannot be written to', (tester) async {
    contacts.contacts = [Contact(name: 'Alex', destination: peerHex)];
    await start(tester);
    await open(tester, 'Contacts');
    await open(tester, 'Message Alex');

    expect(find.textContaining('not been heard'), findsOneWidget);
    expect(find.byIcon(Icons.send), findsNothing);
    await finish(tester);
  });

  testWidgets('importing an identity warns about sharing it', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => importIdentity(context, harness.session),
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, 'Start');
    expect(find.textContaining('either one'), findsNothing);
    await tester.enterText(
      find.byType(TextField),
      encodeIdentity(harness.identity),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('either one'), findsOneWidget);
  });

  testWidgets('a contact can be only written to', (tester) async {
    await start(tester, connect: false);
    await open(tester, 'Contacts');
    await tap(tester, 'Add contact');
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Sam');
    await tap(tester, 'Save');
    expect(find.textContaining('Enter 32 hexadecimal'), findsOneWidget);
    await tester.enterText(fields.at(2), sam);
    await tap(tester, 'Save');

    expect(contacts.contacts.single.destination, isNull);
    expect(contacts.contacts.single.messageAddress, sam);
    // Choosing them opens the conversation: there is no one to call.
    await tap(tester, 'Sam');
    expect(find.byIcon(Icons.send), findsOneWidget);
    await finish(tester);
  });

  testWidgets('the message format is chosen on the messages screen', (
    tester,
  ) async {
    await start(tester);
    await open(tester, 'Messages');
    await open(tester, 'Message format');

    CheckedPopupMenuItem<MessageFormat> item(String label) => tester.widget(
      find.widgetWithText(CheckedPopupMenuItem<MessageFormat>, label),
    );
    expect(item('LXMF (Sideband and RMobl)').checked, isTrue);
    await tap(tester, 'rmobl.pm (RMobl only, smaller)');

    expect(messaging.format, MessageFormat.compact);
    await open(tester, 'Message format');
    expect(item('rmobl.pm (RMobl only, smaller)').checked, isTrue);
    await finish(tester);
  });

  testWidgets('says why a message could not be delivered', (tester) async {
    contacts.contacts = [Contact(name: 'Alex', messageAddress: alex)];
    await start(tester);
    messaging.format = MessageFormat.compact;
    await open(tester, 'Contacts');
    await open(tester, 'Message Alex');
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump();
    await open(tester, 'Send');
    await tester.pump(const Duration(seconds: 31));

    expect(
      find.textContaining('they have not been heard taking rmobl.pm'),
      findsOneWidget,
    );
    await finish(tester);
  });
}
