import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/contacts/contact.dart';
import 'package:rmobl/main.dart';
import 'package:rmobl/ptt/identity_text.dart';

import 'package:rmobl/ptt/ptt_session.dart';

import 'ptt_fakes.dart';

void main() {
  late PttHarness harness;
  late MemoryContactsStore contacts;

  Future<void> open(
    WidgetTester tester, {
    List<Contact> saved = const [],
  }) async {
    contacts = MemoryContactsStore()..contacts = saved;
    harness = PttHarness();
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RmoblApp(createPtt: () => harness.session, contactsStore: contacts),
    );
    await tester.tap(find.text('Push to talk'));
    await tester.pump();
  }

  Future<void> connect(WidgetTester tester) async {
    await tester.enterText(find.widgetWithText(TextField, 'Host'), 'hub');
    await tester.tap(find.text('Connect to server'));
    await tester.pump();
  }

  Future<void> linkPeer(WidgetTester tester) async {
    await connect(tester);
    harness.transport.deliver(announceFrom(peer));
    await tester.pump();
    await tester.tap(find.widgetWithText(ListTile, peerHex));
    await tester.pump();
    harness.transport.deliver(linked(peer));
    harness.transport.deliver(payload([3]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  }

  Future<void> linkPeerNamed(WidgetTester tester, String name) async {
    await connect(tester);
    harness.transport.deliver(announceFrom(peer));
    await tester.pump();
    await tester.tap(find.widgetWithText(ListTile, name));
    await tester.pump();
    harness.transport.deliver(linked(peer));
    harness.transport.deliver(payload([3]));
    await tester.pump();
  }

  String destinationText(WidgetTester tester) => tester
      .widget<TextField>(
        find.widgetWithText(TextField, 'Reticulum destination'),
      )
      .controller!
      .text;

  // Connected sessions hold a timer, so each test disconnects.
  Future<void> disconnect(WidgetTester tester) async {
    await tester.tap(find.text('Disconnect from server'));
    await tester.pump();
  }

  testWidgets('offers a live connection in both modes', (tester) async {
    await open(tester);
    expect(find.text('Connect to server'), findsOneWidget);
    expect(find.text('Live push-to-talk over Reticulum'), findsOneWidget);

    await tester.tap(find.text('Call'));
    await tester.pump();

    expect(find.text('Connect to server'), findsOneWidget);
    expect(find.text('Live calls over Reticulum'), findsOneWidget);
  });

  testWidgets('shows the local destination once connected', (tester) async {
    await open(tester);
    await connect(tester);

    expect(harness.address, 'hub:4242');
    expect(find.text(localHex), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('talks to a chosen peer while the button is held', (
    tester,
  ) async {
    await open(tester);
    await linkPeer(tester);
    expect(destinationText(tester), peerHex);

    final press = await tester.startGesture(
      tester.getCenter(find.text('Hold to talk')),
    );
    await tester.pump();
    expect(find.text('Release to stop'), findsOneWidget);
    harness.audio.speak(5);
    await press.up();
    await tester.pump();

    expect(harness.node.payloads, [
      [1, 5],
      [2],
    ]);
    expect(harness.audio.capturing, isFalse);
    await disconnect(tester);
  });

  testWidgets('choosing a peer who accepts offers to save it', (tester) async {
    await open(tester);
    await connect(tester);
    harness.transport.deliver(announceFrom(peer));
    await tester.pump();
    await tester.tap(find.widgetWithText(ListTile, peerHex));
    await tester.pump();
    harness.transport.deliver(linked(peer));
    await tester.pump();
    expect(find.text('Save contact'), findsNothing);

    harness.transport.deliver(payload([3]));
    await tester.pumpAndSettle();

    expect(find.text('Save contact'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Ada');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(contacts.contacts.single.destination, peerHex);
    await disconnect(tester);
  });

  testWidgets('does not talk without a link', (tester) async {
    await open(tester);
    await connect(tester);

    await tester.tap(find.text('Hold to talk'));
    await tester.pump();

    expect(harness.audio.captures, 0);
    await disconnect(tester);
  });

  testWidgets('a typed destination is selected', (tester) async {
    await open(tester);
    await connect(tester);

    await tester.enterText(
      find.widgetWithText(TextField, 'Reticulum destination'),
      peerHex,
    );

    expect(harness.node.calls, [peerHex]);
    await disconnect(tester);
  });

  testWidgets('an incoming caller is shown and can be accepted', (
    tester,
  ) async {
    await open(tester);
    await connect(tester);

    harness.transport.deliver(incomingFrom(peer));
    await tester.pump();

    expect(find.text('Incoming caller'), findsOneWidget);
    expect(find.text(peerHex), findsOneWidget);
    expect(destinationText(tester), isEmpty);

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    harness.transport.deliver(payload([1, 3]));
    await tester.pump();

    expect(find.text('Accept'), findsNothing);
    expect(destinationText(tester), peerHex);
    expect(find.text('Receiving'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('an accepted caller is not carried into the next connection', (
    tester,
  ) async {
    await open(tester);
    await connect(tester);
    harness.transport.deliver(incomingFrom(peer));
    await tester.pump();
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await disconnect(tester);

    expect(destinationText(tester), isEmpty);
    await connect(tester);
    expect(harness.node.calls, isEmpty);
    await disconnect(tester);
  });

  testWidgets('a chosen destination stays for the next connection', (
    tester,
  ) async {
    await open(tester);
    await linkPeer(tester);

    await disconnect(tester);

    expect(destinationText(tester), peerHex);
  });

  Future<void> ring(WidgetTester tester) async {
    await connect(tester);
    harness.transport.deliver(incomingFrom(peer));
    await tester.pump();
  }

  testWidgets('a contact set to be accepted is not asked about', (
    tester,
  ) async {
    await open(
      tester,
      saved: [Contact(name: 'Ada', destination: peerHex, autoAccept: true)],
    );
    await ring(tester);

    expect(find.text('Accept'), findsNothing);
    expect(find.text('Ready to talk'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('an ordinary contact is named but still asked about', (
    tester,
  ) async {
    await open(
      tester,
      saved: [Contact(name: 'Ada', destination: peerHex)],
    );
    await ring(tester);

    expect(find.text('Ada'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    await disconnect(tester);
  });

  Future<void> accept(WidgetTester tester) async {
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
  }

  testWidgets('accepting a new caller offers to save it', (tester) async {
    await open(tester);
    await ring(tester);

    await accept(tester);

    // The call is answered already; saving does not hold it up.
    expect(harness.node.payloads.last, [pttAccept]);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Ada');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(contacts.contacts.single.name, 'Ada');
    expect(contacts.contacts.single.destination, peerHex);
    expect(contacts.contacts.single.autoAccept, isFalse);
    expect(find.widgetWithText(ListTile, 'Ada'), findsNothing);
    await disconnect(tester);
  });

  testWidgets('a caller need not be saved', (tester) async {
    await open(tester);
    await ring(tester);
    await accept(tester);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(contacts.contacts, isEmpty);
    expect(find.text('Ready to talk'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('accepting a saved contact asks nothing more', (tester) async {
    await open(
      tester,
      saved: [Contact(name: 'Ada', destination: peerHex)],
    );
    await ring(tester);

    await accept(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Ready to talk'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('always accept saves a new caller as a contact', (tester) async {
    await open(tester);
    await ring(tester);

    await tester.tap(find.text('Always accept'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Ada');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(contacts.contacts.single.name, 'Ada');
    expect(contacts.contacts.single.destination, peerHex);
    expect(contacts.contacts.single.autoAccept, isTrue);
    expect(find.text('Ready to talk'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('always accept keeps the name of a saved contact', (
    tester,
  ) async {
    await open(
      tester,
      saved: [Contact(name: 'Ada', destination: peerHex)],
    );
    await ring(tester);

    await tester.tap(find.text('Always accept'));
    await tester.pumpAndSettle();

    expect(contacts.contacts.single.name, 'Ada');
    expect(contacts.contacts.single.autoAccept, isTrue);
    expect(find.text('Ready to talk'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('cancelling the name leaves the caller unanswered', (
    tester,
  ) async {
    await open(tester);
    await ring(tester);

    await tester.tap(find.text('Always accept'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(contacts.contacts, isEmpty);
    expect(find.text('Accept'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('automatic acceptance can be switched off in contacts', (
    tester,
  ) async {
    await open(
      tester,
      saved: [Contact(name: 'Ada', destination: peerHex, autoAccept: true)],
    );
    await tester.tap(find.byTooltip('Contacts'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Manage Ada'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accept calls automatically'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(contacts.contacts.single.autoAccept, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await ring(tester);

    expect(find.text('Accept'), findsOneWidget);
    await disconnect(tester);
  });

  Future<void> openDialog(WidgetTester tester, String button) async {
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
  }

  testWidgets('the private key is shown only after a warning', (tester) async {
    await open(tester);
    final key = encodeIdentity(harness.identity);

    await openDialog(tester, 'Export identity');
    expect(find.textContaining('impersonate you'), findsOneWidget);
    expect(find.text(key), findsNothing);
    await openDialog(tester, 'Show key');

    expect(find.text(key), findsOneWidget);
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(harness.store.copied, key);
    await openDialog(tester, 'Close');
    expect(find.text(key), findsNothing);
  });

  testWidgets('cancelling the warning shows no key', (tester) async {
    await open(tester);

    await openDialog(tester, 'Export identity');
    await openDialog(tester, 'Cancel');

    expect(find.text(encodeIdentity(harness.identity)), findsNothing);
    expect(find.text('Show key'), findsNothing);
  });

  testWidgets('imports a pasted identity', (tester) async {
    await open(tester);
    final other = Uint8List.fromList(List.generate(64, (i) => 200 - i));

    await openDialog(tester, 'Import identity');
    await tester.enterText(
      find.widgetWithText(TextField, 'Private key'),
      encodeIdentity(other),
    );
    await openDialog(tester, 'Replace identity');

    expect(harness.store.saved, other);
    expect(find.text('Identity imported.'), findsOneWidget);
  });

  testWidgets('keeps the identity when the pasted text is not one', (
    tester,
  ) async {
    await open(tester);

    await openDialog(tester, 'Import identity');
    await tester.enterText(
      find.widgetWithText(TextField, 'Private key'),
      'not a key',
    );
    await openDialog(tester, 'Replace identity');

    expect(find.text('This is not a private identity key.'), findsOneWidget);
    expect(harness.store.saved, harness.identity);
    await openDialog(tester, 'Cancel');
  });

  final fromFile = Uint8List.fromList(List.generate(64, (i) => 100 + i));

  Future<void> chooseFile(WidgetTester tester) async {
    await openDialog(tester, 'Import identity');
    await openDialog(tester, 'Choose file');
  }

  testWidgets('shows the messaging address of the key to be imported', (
    tester,
  ) async {
    await open(tester);
    harness.files.chosen = fromFile;
    String address(int first) =>
        'Sideband address: ${first.toRadixString(16).padLeft(2, '0') * 16}';

    await openDialog(tester, 'Import identity');
    expect(find.textContaining('Sideband address:'), findsNothing);
    await openDialog(tester, 'Choose file');
    expect(find.text(address(100)), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Private key'),
      'not a key',
    );
    await tester.pump();
    expect(find.textContaining('Sideband address:'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextField, 'Private key'),
      encodeIdentity(harness.identity),
    );
    await tester.pump();
    expect(find.text(address(0)), findsOneWidget);

    await openDialog(tester, 'Cancel');
    expect(harness.store.saved, harness.identity);
  });

  testWidgets('imports the identity in a chosen file', (tester) async {
    await open(tester);
    harness.files.chosen = fromFile;

    await chooseFile(tester);
    expect(find.text('Identity read from the file.'), findsOneWidget);
    expect(harness.store.saved, harness.identity);
    await openDialog(tester, 'Replace identity');

    expect(harness.store.saved, fromFile);
    expect(find.text('Identity imported.'), findsOneWidget);
  });

  testWidgets('says when a file holds no identity or cannot be read', (
    tester,
  ) async {
    await open(tester);
    harness.files.chosen = Uint8List.fromList('notes'.codeUnits);

    await chooseFile(tester);
    expect(find.text('No identity was found in this file.'), findsOneWidget);

    harness.files.failing = true;
    await openDialog(tester, 'Choose file');
    expect(find.text('Could not read the file.'), findsOneWidget);
    await openDialog(tester, 'Cancel');
    expect(harness.store.saved, harness.identity);
  });

  testWidgets('a cancelled file choice changes nothing', (tester) async {
    await open(tester);

    await chooseFile(tester);

    expect(find.text('Identity read from the file.'), findsNothing);
    expect(find.text('Replace identity'), findsOneWidget);
    await openDialog(tester, 'Cancel');
  });

  testWidgets('typing replaces a chosen file', (tester) async {
    await open(tester);
    harness.files.chosen = fromFile;
    await chooseFile(tester);

    await tester.enterText(
      find.widgetWithText(TextField, 'Private key'),
      'not a key',
    );
    await openDialog(tester, 'Replace identity');

    expect(find.text('This is not a private identity key.'), findsOneWidget);
    expect(harness.store.saved, harness.identity);
    await openDialog(tester, 'Cancel');
  });

  testWidgets('the identity cannot be managed while connected', (tester) async {
    await open(tester);
    await connect(tester);

    expect(find.text('Export identity'), findsNothing);
    expect(find.text('Import identity'), findsNothing);
    await disconnect(tester);
  });

  testWidgets('shows who disconnected and drops them from the list', (
    tester,
  ) async {
    await open(
      tester,
      saved: [Contact(name: 'Ada', destination: peerHex)],
    );
    await linkPeerNamed(tester, 'Ada');

    harness.transport.deliver(leavingFrom(peer));
    await tester.pump();

    expect(
      find.text('Ada disconnected. When it returns, choose it to call again.'),
      findsOneWidget,
    );
    expect(find.widgetWithText(ListTile, 'Ada'), findsNothing);
    await disconnect(tester);
  });

  testWidgets('an incoming caller can be declined', (tester) async {
    await open(tester);
    await connect(tester);
    harness.transport.deliver(incomingFrom(peer));
    await tester.pump();

    await tester.tap(find.text('Decline'));
    await tester.pump();

    expect(harness.node.hangUps, 1);
    expect(find.text('Accept'), findsNothing);
    expect(find.text('Declined the caller.'), findsOneWidget);
    expect(destinationText(tester), isEmpty);
    await disconnect(tester);
  });

  testWidgets('ends a call and stays connected to the server', (tester) async {
    await open(tester);
    await linkPeer(tester);

    await tester.tap(find.text('Disconnect from peer'));
    await tester.pump();

    expect(harness.node.hangUps, 1);
    expect(find.text('Disconnected from the peer.'), findsOneWidget);
    expect(find.text('Disconnect from peer'), findsNothing);
    expect(find.text('Disconnect from server'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('offers no call to end while there is none', (tester) async {
    await open(tester);
    await connect(tester);
    expect(find.text('Disconnect from peer'), findsNothing);

    harness.transport.deliver(incomingFrom(peer));
    await tester.pump();
    // A caller still waiting is declined instead.
    expect(find.text('Disconnect from peer'), findsNothing);
    await disconnect(tester);
  });

  testWidgets('hiding the app disconnects', (tester) async {
    await open(tester);
    await linkPeer(tester);

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(harness.transport.closed, isTrue);
    expect(find.text('Connect to server'), findsOneWidget);
  });

  testWidgets('switching to Call keeps the connection', (tester) async {
    await open(tester);
    await connect(tester);

    await tester.tap(find.text('Call'));
    await tester.pump();

    expect(harness.transport.closed, isFalse);
    await disconnect(tester);
  });
}
