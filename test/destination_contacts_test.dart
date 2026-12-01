import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/contacts/contact.dart';
import 'package:rmobl/contacts/contacts_store.dart';
import 'package:rmobl/main.dart';

import 'ptt_fakes.dart';

class _Store implements ContactsStore {
  _Store([this.contacts = const []]);

  List<Contact> contacts;
  bool failing = false;

  @override
  Future<List<Contact>> read() async {
    if (failing) throw StateError('unreadable');
    return List.of(contacts);
  }

  @override
  Future<void> write(List<Contact> updated) async => contacts = updated;
}

void main() {
  final ada = Contact(name: 'Ada', destination: peerHex);
  final choose = find.byTooltip('Choose contact');
  final box = find.widgetWithText(TextField, 'Reticulum destination');

  String text(WidgetTester tester) =>
      tester.widget<TextField>(box).controller!.text;

  testWidgets('fills the destination with a chosen contact', (tester) async {
    await tester.pumpWidget(RmoblApp(contactsStore: _Store([ada])));
    await tester.pumpAndSettle();

    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(find.text(peerHex), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, 'Ada'));
    await tester.pumpAndSettle();

    expect(text(tester), peerHex);
    expect(find.text('Ada'), findsOneWidget);
    expect(find.text('Ready to call'), findsOneWidget);
  });

  testWidgets('names a typed destination that is a contact', (tester) async {
    await tester.pumpWidget(RmoblApp(contactsStore: _Store([ada])));
    await tester.pumpAndSettle();

    await tester.enterText(box, peerHex.toUpperCase());
    await tester.pump();

    expect(find.text('Ada'), findsOneWidget);
    await tester.enterText(box, localHex);
    await tester.pump();
    expect(find.text('Ada'), findsNothing);
    expect(find.text('32 hexadecimal characters'), findsOneWidget);
  });

  testWidgets('says when there are no contacts to choose', (tester) async {
    await tester.pumpWidget(RmoblApp(contactsStore: _Store()));
    await tester.pumpAndSettle();

    await tester.tap(choose);
    await tester.pumpAndSettle();

    expect(find.text('No contacts yet'), findsOneWidget);
  });

  testWidgets('says when contacts cannot be loaded', (tester) async {
    await tester.pumpWidget(
      RmoblApp(contactsStore: _Store([ada])..failing = true),
    );
    await tester.pumpAndSettle();

    await tester.tap(choose);
    await tester.pumpAndSettle();

    expect(find.text('Could not load contacts'), findsOneWidget);
  });

  testWidgets('cannot change the destination during a call', (tester) async {
    await tester.pumpWidget(RmoblApp(contactsStore: _Store([ada])));
    await tester.enterText(box, localHex);
    await tester.pump();
    await tester.tap(find.text('Start call'));
    await tester.pump();

    await tester.tap(choose);
    await tester.pumpAndSettle();

    expect(find.widgetWithText(ListTile, 'Ada'), findsNothing);
  });

  testWidgets('a chosen contact is called when connected', (tester) async {
    final harness = PttHarness();
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RmoblApp(createPtt: () => harness.session, contactsStore: _Store([ada])),
    );
    await tester.tap(find.text('Push to talk'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Host'), 'hub');
    await tester.tap(find.text('Connect to server'));
    await tester.pump();

    await tester.tap(choose);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Ada'));
    await tester.pumpAndSettle();

    expect(harness.node.calls, hasLength(1));
    await tester.tap(find.text('Disconnect from server'));
    await tester.pump();
  });
}
