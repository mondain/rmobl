import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/contacts/contact.dart';
import 'package:rmobl/main.dart';
import 'package:rmobl/ptt/ptt_connection.dart';

import 'ptt_fakes.dart';

const _offer = 6, _answer = 7, _decline = 8, _ringing = 10, _still = 11;

void main() {
  late PttHarness harness;
  late MemoryContactsStore contacts;

  Future<void> open(WidgetTester tester) async {
    contacts = MemoryContactsStore();
    harness = PttHarness();
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RmoblApp(createPtt: () => harness.session, contactsStore: contacts),
    );
  }

  Future<void> connect(WidgetTester tester) async {
    await tester.enterText(find.widgetWithText(TextField, 'Host'), 'hub');
    await tester.tap(find.text('Connect to server'));
    await tester.pump();
    harness.transport.deliver(announceFrom(peer));
    await tester.pump();
  }

  Future<void> deliver(WidgetTester tester, List<int> bytes) async {
    harness.transport.deliver(payload(bytes));
    await tester.pump();
  }

  Future<void> incoming(WidgetTester tester) async {
    harness.transport.deliver(incomingFrom(peer));
    await deliver(tester, [_offer]);
  }

  Future<void> disconnect(WidgetTester tester) async {
    await tester.tap(find.text('Disconnect from server'));
    await tester.pump();
  }

  Future<void> switchTo(WidgetTester tester, String mode) async {
    await tester.tap(find.text(mode));
    await tester.pump();
  }

  List<int> sent() => [for (final p in harness.node.payloads) p.first];
  FilledButton button(WidgetTester tester, String label) => tester.widget(
    find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is FilledButton),
    ),
  );

  testWidgets('choosing a peer in Call mode does not link', (tester) async {
    await open(tester);
    await connect(tester);

    await tester.tap(find.widgetWithText(ListTile, peerHex));
    await tester.pump();

    expect(harness.node.calls, isEmpty);
    expect(button(tester, 'Start call').onPressed, isNotNull);
    await disconnect(tester);
  });

  testWidgets('start call calls the destination, and cancel gives up', (
    tester,
  ) async {
    await open(tester);
    await connect(tester);
    await tester.tap(find.widgetWithText(ListTile, peerHex));
    await tester.pump();

    await tester.tap(find.text('Start call'));
    await tester.pump();
    harness.transport.deliver(linked(peer));
    await tester.pump();

    expect(harness.node.calls, [peerHex]);
    expect(sent(), [_offer]);
    await deliver(tester, [_ringing]);
    expect(find.text('Ringing'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();

    expect(find.text('Start call'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('an answered call shows the time, mute, speaker and hang up', (
    tester,
  ) async {
    await open(tester);
    // Saved already, so the answer brings no offer to save it.
    contacts.contacts = [Contact(name: 'Ada', destination: peerHex)];
    await connect(tester);
    await tester.tap(find.widgetWithText(ListTile, peerHex));
    await tester.pump();
    await tester.tap(find.text('Start call'));
    await tester.pump();
    harness.transport.deliver(linked(peer));
    await deliver(tester, [_answer]);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 3));
      await deliver(tester, [_still]);
    }

    expect(find.text('00:12'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilterChip, 'Speaker'));
    await tester.pump();
    expect(harness.device.log.last, 'speaker true');
    await tester.tap(find.widgetWithText(FilterChip, 'Mute'));
    await tester.pump();
    expect(harness.session.calls!.muted, isTrue);

    await tester.tap(find.text('Hang up'));
    await tester.pump();

    expect(find.text('Start call'), findsOneWidget);
    expect(find.text('Hang up'), findsNothing);
    await disconnect(tester);
  });

  testWidgets('an incoming call shows Answer in push-to-talk mode', (
    tester,
  ) async {
    await open(tester);
    await switchTo(tester, 'Push to talk');
    await connect(tester);

    await incoming(tester);

    expect(find.text('Answer'), findsOneWidget);
    expect(find.text('Hold to talk'), findsNothing);
    await tester.tap(find.text('Decline'));
    await tester.pump();
    expect(sent(), contains(_decline));
    expect(find.text('Hold to talk'), findsOneWidget);
    await disconnect(tester);
  });

  Future<void> place(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(ListTile, peerHex));
    await tester.pump();
    await tester.tap(find.text('Start call'));
    await tester.pump();
    harness.transport.deliver(linked(peer));
    await tester.pump();
  }

  testWidgets('the caller is offered to save a peer who answers', (
    tester,
  ) async {
    await open(tester);
    await connect(tester);
    await place(tester);
    await deliver(tester, [_ringing]);
    expect(find.text('Save contact'), findsNothing);

    await deliver(tester, [_answer]);
    await tester.pumpAndSettle();

    expect(find.text('Save contact'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Ada');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(contacts.contacts.single.name, 'Ada');
    expect(contacts.contacts.single.destination, peerHex);
    expect(find.text('Hang up'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('the caller is not asked about an unanswered call', (
    tester,
  ) async {
    await open(tester);
    await connect(tester);
    await place(tester);
    await deliver(tester, [_ringing]);

    await deliver(tester, [_decline]);
    await tester.pumpAndSettle();

    expect(find.text('Save contact'), findsNothing);
    await disconnect(tester);
  });

  testWidgets('answer then offers to save a new caller', (tester) async {
    await open(tester);
    await connect(tester);
    await incoming(tester);

    await tester.tap(find.text('Answer'));
    await tester.pumpAndSettle();
    expect(sent(), contains(_answer));
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Ada');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(contacts.contacts.single.name, 'Ada');
    expect(find.text('Ada'), findsWidgets);
    expect(find.text('Hang up'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('switching mode keeps the connection', (tester) async {
    await open(tester);
    await connect(tester);

    await switchTo(tester, 'Push to talk');
    await switchTo(tester, 'Call');

    expect(find.text('Disconnect from server'), findsOneWidget);
    expect(harness.transport.closed, isFalse);
    await disconnect(tester);
  });

  testWidgets('a destination chosen in Call mode links on push-to-talk', (
    tester,
  ) async {
    await open(tester);
    await connect(tester);
    await tester.tap(find.widgetWithText(ListTile, peerHex));
    await tester.pump();

    await switchTo(tester, 'Push to talk');

    expect(harness.node.calls, [peerHex]);
    await disconnect(tester);
  });

  testWidgets('cannot switch mode in a call', (tester) async {
    await open(tester);
    await connect(tester);
    await incoming(tester);

    await switchTo(tester, 'Push to talk');

    expect(find.text('Hold to talk'), findsNothing);
    expect(find.text('Answer'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('a peer cannot be chosen in a call', (tester) async {
    await open(tester);
    await connect(tester);
    await incoming(tester);

    expect(
      tester.widget<ListTile>(find.widgetWithText(ListTile, peerHex)).onTap,
      isNull,
    );
    await disconnect(tester);
  });

  testWidgets('choosing a contact does not end a ringing call', (tester) async {
    await open(tester);
    await switchTo(tester, 'Push to talk');
    await connect(tester);
    contacts.contacts = [
      Contact(name: 'Bea', destination: '00112233445566778899aabbccddeeff'),
    ];
    await tester.tap(find.byTooltip('Contacts'));
    await tester.pumpAndSettle();

    await incoming(tester);
    await tester.tap(find.text('Bea'));
    await tester.pumpAndSettle();

    expect(find.text('Answer'), findsOneWidget);
    expect(harness.node.calls, isEmpty);
    await disconnect(tester);
  });

  testWidgets('an incoming call can be answered on a small screen', (
    tester,
  ) async {
    await open(tester);
    await connect(tester);
    tester.view.physicalSize = const Size(400, 500);
    await tester.pump();

    await incoming(tester);

    expect(find.text('Answer').hitTestable(), findsOneWidget);
    expect(find.text('Decline').hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(800, 2000);
    await tester.pump();
    await disconnect(tester);
  });

  testWidgets('a call keeps the app on screen, with the call at the bottom', (
    tester,
  ) async {
    await open(tester);
    await connect(tester);

    await incoming(tester);

    expect(find.text('RMobl').hitTestable(), findsOneWidget);
    expect(tester.getCenter(find.text('Answer')).dy, greaterThan(1500));
    await disconnect(tester);
  });

  testWidgets('over a radio, calls need a server', (tester) async {
    await open(tester);
    await harness.session.open(
      PttConnection(open: () async => harness.transport, radio: true),
    );
    await tester.pump();
    await tester.enterText(
      find.widgetWithText(TextField, 'Reticulum destination'),
      peerHex,
    );
    await tester.pump();

    expect(find.text('Calls need a server connection.'), findsOneWidget);
    expect(button(tester, 'Start call').onPressed, isNull);
    await tester.tap(find.text('Disconnect from radio'));
    await tester.pump();
  });
}
