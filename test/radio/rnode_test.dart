import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/radio/air.dart';
import 'package:rmobl/radio/radio_settings.dart';
import 'package:rmobl/radio/rnode.dart';

import 'fake_rnode.dart';

const settings = RadioSettings(
  frequency: 915000000,
  bandwidth: 125000,
  spreadingFactor: 8,
  codingRate: 5,
  txPower: 7,
);

Future<RNode> start(FakeRNode device) => RNode.start(
  device,
  settings,
  settle: Duration.zero,
  timeout: const Duration(milliseconds: 100),
);

void main() {
  test('detects the device and configures the radio', () async {
    final device = FakeRNode();
    await start(device);

    final sent = {for (final f in device.written) f.command: f.data};
    expect(sent[0x08], [0x73]);
    expect(sent[0x01], [0x36, 0x89, 0xca, 0xc0]);
    expect(sent[0x02], [0x00, 0x01, 0xe8, 0x48]);
    expect(sent[0x03], [7]);
    expect(sent[0x04], [8]);
    expect(sent[0x05], [5]);
    expect(sent[0x06], [1]);
    expect(device.written.any((f) => f.command == 0x00), isFalse);
  });

  test('rejects old firmware before configuring and closes the port', () async {
    final device = FakeRNode(firmware: [1, 51]);

    await expectLater(start(device), throwsA(isA<RNodeException>()));
    expect(
      device.written.any((f) => f.command >= 1 && f.command <= 5),
      isFalse,
    );
    expect(device.closed, isTrue);
  });

  test('fails when the radio reports a different setting', () async {
    final device = FakeRNode(
      changed: {
        3: [2],
      },
    );

    await expectLater(
      start(device),
      throwsA(
        isA<RNodeException>().having(
          (e) => e.message,
          'message',
          contains('TX power'),
        ),
      ),
    );
    expect(device.written.last.command, 0x0a);
    expect(device.closed, isTrue);
  });

  test('accepts a frequency within the register step', () async {
    await start(
      FakeRNode(
        changed: {
          1: [0x36, 0x89, 0xca, 0xfd],
        },
      ),
    );
  });

  test('delivers received packets with their signal figures', () async {
    final device = FakeRNode();
    final radio = await start(device);
    final next = radio.packets.first;

    device.reply(0x23, [57]);
    device.reply(0x24, [0xf6]);
    device.reply(0x00, [1, 2, 3]);

    final packet = await next;
    expect(packet.data, [1, 2, 3]);
    expect(packet.rssi, -100);
    expect(packet.snr, -2.5);
  });

  test('sends a packet and turns the radio off on stop', () async {
    final device = FakeRNode();
    final radio = await start(device);

    await radio.send(Uint8List.fromList([9, 8]));
    expect(device.written.last.command, 0x00);
    expect(device.written.last.data, [9, 8]);

    await radio.stop();
    expect(device.written[device.written.length - 2].data, [0]);
    expect(device.written[device.written.length - 2].command, 0x06);
    expect(device.closed, isTrue);
    await expectLater(radio.send(Uint8List(1)), throwsA(isA<RNodeException>()));
  });

  test('ends the packet stream with an error when unplugged', () async {
    final device = FakeRNode();
    final radio = await start(device);
    final failure = expectLater(
      radio.packets,
      emitsInOrder([emitsError(isA<RNodeException>()), emitsDone]),
    );

    device.unplug();
    await failure;
  });

  test('validates settings', () {
    expect(settings.problem, isNull);
    expect(
      const RadioSettings(
        frequency: 1000,
        bandwidth: 125000,
        spreadingFactor: 8,
        codingRate: 5,
        txPower: 7,
      ).problem,
      contains('Frequency'),
    );
  });

  RadioSettings at(
    int bandwidth,
    int spreadingFactor, {
    double? airtimeShort,
    double? airtimeLong,
  }) => RadioSettings(
    frequency: 920000000,
    bandwidth: bandwidth,
    spreadingFactor: spreadingFactor,
    codingRate: 5,
    txPower: 2,
    airtimeShort: airtimeShort,
    airtimeLong: airtimeLong,
  );

  test('computes the on-air bitrate as Reticulum does', () {
    expect(radioBitrate(at(500000, 8)), 12500);
    expect(radioBitrate(at(125000, 7)), 5469);
  });

  test('sends airtime limits before the radio goes on', () async {
    final device = FakeRNode();
    await RNode.start(
      device,
      at(500000, 8, airtimeShort: 1.5, airtimeLong: 10),
      settle: Duration.zero,
      timeout: const Duration(milliseconds: 100),
    );

    final commands = [for (final f in device.written) f.command];
    final sent = {for (final f in device.written) f.command: f.data};
    expect(sent[0x0b], [0x00, 0x96]);
    expect(sent[0x0c], [0x03, 0xe8]);
    expect(commands.indexOf(0x0b), lessThan(commands.indexOf(0x06)));
    expect(commands.indexOf(0x0c), lessThan(commands.indexOf(0x06)));
  });

  test('sends no airtime limit unless one is given', () async {
    final device = FakeRNode();
    await start(device);

    expect(
      device.written.any((f) => f.command == 0x0b || f.command == 0x0c),
      isFalse,
    );
  });

  test('rejects an airtime limit outside 0 to 100', () {
    const problem = 'Airtime limits must be above 0 and at most 100 percent';
    expect(at(500000, 8, airtimeShort: 0).problem, problem);
    expect(at(500000, 8, airtimeLong: 101).problem, problem);
    expect(at(500000, 8, airtimeShort: 0.01, airtimeLong: 100).problem, isNull);
  });

  test('reports each READY', () async {
    final device = FakeRNode();
    final radio = await start(device);
    var ready = 0;
    radio.ready.listen((_) => ready++);

    device.reply(0x0f, [1]);
    device.reply(0x0f, [1]);
    await Future<void>.delayed(Duration.zero);

    expect(ready, 2);
  });
}
