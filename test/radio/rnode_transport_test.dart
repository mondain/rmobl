import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/radio/radio_settings.dart';
import 'package:rmobl/radio/rnode.dart';
import 'package:rmobl/radio/rnode_transport.dart';

import 'fake_rnode.dart';

const settings = RadioSettings(
  frequency: 920000000,
  bandwidth: 500000,
  spreadingFactor: 8,
  codingRate: 5,
  txPower: 2,
);

void main() {
  late FakeRNode device;

  Future<RNodeTransport> open(
    WidgetTester tester, {
    bool answersReady = true,
    int bitrate = 12500,
  }) async {
    device = FakeRNode(answersReady: answersReady);
    RNode? radio;
    RNode.start(
      device,
      settings,
      settle: Duration.zero,
    ).then((started) => radio = started);
    for (var i = 0; i < 10 && radio == null; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    return RNodeTransport(radio!, bitrate: bitrate);
  }

  /// The first byte of each data frame written to the radio.
  List<int> sent() => [
    for (final frame in device.written)
      if (frame.command == 0x00) frame.data.first,
  ];

  bool off() => device.written.any(
    (frame) => frame.command == 0x06 && frame.data.first == 0,
  );

  Uint8List packet(int first, [int size = 3]) => Uint8List(size)..[0] = first;

  /// Closes, and lets every wait run out.
  Future<void> finish(WidgetTester tester, RNodeTransport transport) async {
    final closing = transport.close();
    await tester.pump(const Duration(seconds: 11));
    await closing;
  }

  test('waits at least 30 s for READY, longer on slow settings', () {
    expect(RNodeTransport.readyWait(12500), const Duration(seconds: 30));
    expect(
      RNodeTransport.readyWait(293),
      greaterThan(const Duration(seconds: 54)),
    );
  });

  testWidgets('delivers received packets', (tester) async {
    final transport = await open(tester);
    final received = <List<int>>[];
    transport.packets.listen(received.add);

    device.reply(0x00, [1, 2, 3]);
    await tester.pump();

    expect(received, [
      [1, 2, 3],
    ]);
    await finish(tester, transport);
  });

  testWidgets('writes one packet per READY', (tester) async {
    final transport = await open(tester, answersReady: false);

    transport.send(packet(1));
    transport.send(packet(2));
    await tester.pump();
    expect(sent(), [1]);

    device.reply(0x0f, [1]);
    await tester.pump();
    expect(sent(), [1, 2]);
    await finish(tester, transport);
  });

  testWidgets('goes on after a lost READY', (tester) async {
    final transport = await open(tester, answersReady: false);

    transport.send(packet(1));
    transport.send(packet(2));
    await tester.pump(const Duration(seconds: 29));
    expect(sent(), [1]);
    await tester.pump(const Duration(seconds: 2));

    expect(sent(), [1, 2]);
    await finish(tester, transport);
  });

  testWidgets('drops the oldest when the queue is full', (tester) async {
    final transport = await open(tester, answersReady: false);

    for (var i = 0; i < 40; i++) {
      transport.send(packet(i));
    }
    for (var i = 0; i < 40; i++) {
      device.reply(0x0f, [1]);
      await tester.pump();
    }

    expect(sent(), [0, for (var i = 8; i < 40; i++) i]);
    await finish(tester, transport);
  });

  testWidgets('turns the radio off after queued packets', (tester) async {
    final transport = await open(tester);
    transport.send(packet(1));
    transport.send(packet(2));

    await finish(tester, transport);

    final order = [
      for (final frame in device.written)
        if (frame.command == 0x00)
          frame.data.first
        else if (frame.command == 0x06 && frame.data.first == 0)
          -1,
    ];
    expect(order, [1, 2, -1]);
    expect(device.closed, isTrue);
  });

  testWidgets('waits for air time before the radio is off', (tester) async {
    // 500 bytes take 4 s at 1000 bit/s, and 2 s are added.
    final transport = await open(tester, bitrate: 1000);
    transport.send(packet(1, 500));
    var closed = false;
    transport.close().then((_) => closed = true);

    await tester.pump(const Duration(milliseconds: 5900));
    expect(off(), isFalse);
    await tester.pump(const Duration(milliseconds: 1100));

    expect(off(), isTrue);
    expect(closed, isTrue);
  });

  testWidgets('closes within 10 s without READY', (tester) async {
    final transport = await open(tester, answersReady: false);
    for (var i = 0; i < 5; i++) {
      transport.send(packet(i));
    }
    var closed = false;
    transport.close().then((_) => closed = true);

    await tester.pump(const Duration(seconds: 10));
    await tester.pump();

    expect(off(), isTrue);
    expect(closed, isTrue);
  });

  testWidgets('ends the packet stream when unplugged', (tester) async {
    final transport = await open(tester, answersReady: false);
    var done = false;
    transport.packets.listen((_) {}, onDone: () => done = true);
    transport.send(packet(1));
    transport.send(packet(2));

    device.unplug();
    await tester.pump();
    var closed = false;
    transport.close().then((_) => closed = true);
    await tester.pump();

    expect(done, isTrue);
    expect(closed, isTrue);
    expect(device.closed, isTrue);
  });

  testWidgets('refuses to send once closed', (tester) async {
    final transport = await open(tester);
    await finish(tester, transport);

    expect(() => transport.send(packet(1)), throwsStateError);
  });

  testWidgets('turns off at once when nothing was sent', (tester) async {
    final transport = await open(tester);
    var closed = false;
    transport.close().then((_) => closed = true);

    await tester.pump(const Duration(milliseconds: 1));

    expect(off(), isTrue);
    expect(closed, isTrue);
  });
}
