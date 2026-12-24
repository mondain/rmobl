import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rmobl/contacts/contact.dart';
import 'package:rmobl/main.dart';
import 'package:rmobl/ptt/ptt_identity.dart';
import 'package:rmobl/ptt/ptt_node.dart';
import 'package:rmobl/ptt/ptt_session.dart';
import 'package:rmobl/storage/app_storage.dart';

import '../test/ptt_fakes.dart';

// Stages the app for the App Store screenshots with made-up peers, and waits
// at each one for tool/store_screenshots.sh to take the picture. Not a test of
// anything. Run it through that script. On a simulator the script passes
// SHOTS_DIR and the test waits for each picture; on an iPhone, where the app
// cannot reach that folder, it prints STORE_SHOT and waits a fixed time.
const _dir = String.fromEnvironment('SHOTS_DIR');

Uint8List _bytes(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

const _me = '7c2e9b41d8a05f63e1b4c7a09d2f8e56';
const _alex = 'f3a91c07be52d84e61f0937ac2b5d018';
const _jordan = '5e08d2b97c41fa3360ab18e4d79c2f65';
const _baseCamp = 'a3f91c07be52d84e61f0937ac2b5d018';
const _ridge = 'c4719eab036d52f8b1e0a97d3c68f245';

/// The fake node with real-looking destinations: the byte the fakes send stands
/// for one of these.
class _Node extends FakePttNode {
  static final _known = {1: _bytes(_alex), 2: _bytes(_jordan)};

  Uint8List _real(Uint8List fake) => _known[fake.first] ?? fake;

  @override
  Uint8List get destination => _bytes(_me);

  @override
  PttEvent? next() => switch (super.next()) {
    PttPeer(:final destination, :final presence) => PttPeer(
      _real(destination),
      presence,
    ),
    PttLinked(:final destination) => PttLinked(_real(destination)),
    PttIncoming(:final destination) => PttIncoming(_real(destination)),
    final other => other,
  };
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // [during] runs about every 100 ms while waiting, to keep a state alive.
  Future<void> shoot(
    WidgetTester tester,
    String name, {
    void Function()? during,
  }) async {
    for (var i = 0; i < 6; i++) {
      during?.call();
      await tester.pump(const Duration(milliseconds: 100));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (_dir.isEmpty) {
      // ignore: avoid_print
      print('STORE_SHOT $name');
      for (var i = 0; i < 100; i++) {
        during?.call();
        await tester.pump(const Duration(milliseconds: 100));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return;
    }
    File('$_dir/$name.req').writeAsStringSync('');
    final done = File('$_dir/$name.ok');
    for (var i = 0; i < 300 && !done.existsSync(); i++) {
      during?.call();
      await tester.pump(const Duration(milliseconds: 100));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(done.existsSync(), isTrue, reason: 'no screenshot of $name');
  }

  testWidgets('stages the store screenshots', (tester) async {
    WidgetsApp.debugAllowBannerOverride = false;
    final transport = FakeTransport();
    final node = _Node();
    final session = PttSession(
      identity: PttIdentity(
        MemorySecretStore()
          ..saved = Uint8List.fromList(List.generate(64, (i) => i)),
        () => Uint8List(64),
      ),
      identityFiles: FakeIdentityFiles(),
      stamp: PttHarness().stamps,
      messagingAddress: (_) => _bytes(_me),
      createNode: (identity, bitrate) => node,
      connect: (host, port) async => transport,
      audio: StreamingAudio(),
      callDevice: FakeCallDevice(),
      createCodec: FirstSampleCodec.new,
      createRadioCodec: FakeRadioCodec.new,
    );
    final saved = <StorageEntry, String>{};
    final contacts = MemoryContactsStore()
      ..contacts = [
        Contact(name: 'Alex', destination: _alex),
        Contact(name: 'Base camp', destination: _baseCamp),
        Contact(name: 'Jordan', destination: _jordan),
        Contact(name: 'Ridge repeater', destination: _ridge),
      ];

    await tester.pumpWidget(
      RmoblApp(
        createPtt: () => session,
        contactsStore: contacts,
        storage: AppStorage(
          read: (entry) async => saved[entry],
          write: (entry, text) async => saved[entry] = text,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await shoot(tester, '01-connect');

    await tester.enterText(
      find.widgetWithText(TextField, 'Host'),
      'hub.example.net',
    );
    await tester.tap(find.text('Connect to server'));
    await tester.pump();
    transport.deliver(announceFrom(1));
    transport.deliver(announceFrom(2));
    await tester.pumpAndSettle();
    await shoot(tester, '02-peers');

    await tester.tap(find.widgetWithText(ListTile, 'Alex'));
    await tester.pump();
    await tester.tap(find.text('Start call'));
    await tester.pump();
    transport.deliver(linked(1));
    transport.deliver(payload([10]));
    await tester.pumpAndSettle();
    await shoot(tester, '03-calling');

    transport.deliver(payload([7]));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 3));
      transport.deliver(payload([11]));
    }
    await tester.pump();
    await shoot(
      tester,
      '04-in-call',
      during: () => transport.deliver(payload([11])),
    );
    await tester.tap(find.text('Hang up'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Push to talk'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Alex'));
    await tester.pump();
    transport.deliver(linked(1));
    transport.deliver(payload([3]));
    await tester.pumpAndSettle();
    await shoot(tester, '05-linked');

    await shoot(
      tester,
      '06-receiving',
      during: () => transport.deliver(payload([1, 3])),
    );

    await tester.tap(find.byTooltip('Contacts'));
    await tester.pumpAndSettle();
    await shoot(tester, '07-contacts');
    await tester.pageBack();
    await tester.pumpAndSettle();

    transport.deliver(payload([2]));
    await tester.tap(find.byTooltip('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    await shoot(tester, '08-dark');

    await tester.tap(find.text('Disconnect from server'));
    await tester.pump();
  });
}
