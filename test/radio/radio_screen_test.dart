import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/main.dart';
import 'package:rmobl/radio/byte_link.dart';
import 'package:rmobl/radio/radio_platform.dart';
import 'package:rmobl/radio/radio_screen.dart';
import 'package:rmobl/radio/reticulum_node.dart';

import 'fake_rnode.dart';

void main() {
  testWidgets('the radio screen is offered only where a radio can be used', (
    tester,
  ) async {
    await tester.pumpWidget(const RmoblApp());
    expect(find.byTooltip('Radio'), findsNothing);

    await tester.pumpWidget(RmoblApp(radio: _Platform(FakeRNode())));
    await tester.tap(find.byTooltip('Radio'));
    await tester.pumpAndSettle();
    expect(find.byType(RadioScreen), findsOneWidget);
  });

  testWidgets('nothing is opened until every setting is entered', (
    tester,
  ) async {
    final platform = _Platform(FakeRNode());
    await tester.pumpWidget(MaterialApp(home: RadioScreen(platform: platform)));

    await press(tester, 'Connect');
    expect(find.text('Required'), findsNWidgets(5));
    expect(platform.portsChosen, 0);
  });

  testWidgets('connects, sends and receives announces, then disconnects', (
    tester,
  ) async {
    final device = FakeRNode();
    await tester.pumpWidget(
      MaterialApp(home: RadioScreen(platform: _Platform(device))),
    );
    await connect(tester);

    expect(find.text('Radio on'), findsOneWidget);
    expect(find.text('ab' * 16), findsOneWidget);
    expect(device.written.any((f) => f.command == 0x00), isFalse);

    await press(tester, 'Send announce');
    expect(device.written.last.command, 0x00);
    expect(device.written.last.data, [1, 2, 3]);

    device.reply(0x23, [57]);
    device.reply(0x24, [8]);
    device.reply(0x00, [7, 7]);
    device.reply(0x00, [9]);
    await tester.pumpAndSettle();
    expect(find.text('cd' * 16), findsOneWidget);
    expect(find.text('RSSI -100 dBm, SNR 2.0 dB'), findsOneWidget);

    await press(tester, 'Disconnect');
    expect(device.closed, isTrue);
    expect(find.text('Connect'), findsOneWidget);
  });

  testWidgets('reports a lost radio', (tester) async {
    final device = FakeRNode();
    await tester.pumpWidget(
      MaterialApp(home: RadioScreen(platform: _Platform(device))),
    );
    await connect(tester);

    device.unplug();
    await tester.pumpAndSettle();
    expect(find.text('The radio was disconnected'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
  });

  testWidgets('leaving the screen turns the radio off', (tester) async {
    final device = FakeRNode();
    await tester.pumpWidget(RmoblApp(radio: _Platform(device)));
    await tester.tap(find.byTooltip('Radio'));
    await tester.pumpAndSettle();
    await connect(tester);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(device.closed, isTrue);
  });
}

Future<void> press(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> connect(WidgetTester tester) async {
  const values = {
    'Frequency (MHz)': '915',
    'Bandwidth (kHz)': '125',
    'Spreading factor': '8',
    'Coding rate (4/x)': '5',
    'TX power (dBm)': '7',
  };
  for (final MapEntry(key: label, :value) in values.entries) {
    await tester.enterText(find.widgetWithText(TextFormField, label), value);
  }
  await press(tester, 'Connect');
  // Boards restart when their port opens, so the screen waits before talking.
  await tester.pump(const Duration(seconds: 2));
  await tester.pumpAndSettle();
}

class _Platform implements RadioPlatform {
  _Platform(this.device);

  final FakeRNode device;
  int portsChosen = 0;

  @override
  Future<ByteLink?> choosePort() async {
    portsChosen++;
    return device;
  }

  @override
  Future<ReticulumNode> loadNode() async => _Node();
}

class _Node implements ReticulumNode {
  @override
  Uint8List get destination => Uint8List(16)..fillRange(0, 16, 0xab);

  @override
  Uint8List announce(DateTime now) => Uint8List.fromList([1, 2, 3]);

  @override
  Uint8List? readAnnounce(Uint8List packet) =>
      packet.length == 2 ? (Uint8List(16)..fillRange(0, 16, 0xcd)) : null;
}
