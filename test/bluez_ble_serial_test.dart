@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/network/packet_transport.dart';
import 'package:rmobl/radio/bluez_ble_serial.dart';

import 'fake_bluez.dart';

const mac = 'CF:00:00:00:00:01';

Matcher says(String text) => throwsA(
  isA<ConnectionException>().having((e) => e.message, 'message', text),
);

void main() {
  late FakeBluez bluez;
  late BluezBleSerial serial;

  Future<void> start({bool adapter = true, bool powered = true}) async {
    bluez = FakeBluez();
    await bluez.start(adapter: adapter, powered: powered);
    addTearDown(bluez.close);
    serial = BluezBleSerial(
      bus: () => DBusClient(bluez.address),
      connectTimeout: const Duration(milliseconds: 500),
    );
  }

  const radio = (id: mac, name: 'RNode 0001');

  test('lists the paired RNodes by name', () async {
    await start();
    await bluez.addRadio('RNode BBBB', 'CF:00:00:00:00:02');
    await bluez.addRadio('RNode AAAA', 'CF:00:00:00:00:03');
    await bluez.addRadio('RNode CCCC', 'CF:00:00:00:00:04', paired: false);
    await bluez.addRadio('Headphones', 'CF:00:00:00:00:05');

    expect(await serial.list(), [
      (id: 'CF:00:00:00:00:03', name: 'RNode AAAA'),
      (id: 'CF:00:00:00:00:02', name: 'RNode BBBB'),
    ]);
  });

  test('says when there is no adapter', () async {
    await start(adapter: false);
    await expectLater(serial.list(), says('This computer has no Bluetooth'));
  });

  test('says when Bluetooth is off', () async {
    await start(powered: false);
    await expectLater(serial.list(), says('Bluetooth is off'));
  });

  test('says when there is no Bluetooth service', () async {
    await start();
    final server = DBusServer();
    addTearDown(server.close);
    final empty = await server.listenAddress(
      DBusAddress.unix(dir: Directory.systemTemp),
    );
    final without = BluezBleSerial(bus: () => DBusClient(empty));

    await expectLater(
      without.list(),
      says('Bluetooth is not available on this computer'),
    );
  });

  test('receives every notification, in order, however close', () async {
    await start();
    final device = await bluez.addRadio('RNode 0001', mac);
    final link = await serial.open(radio);
    final received = <int>[];
    link.incoming.listen(received.addAll);

    // In bursts: the fake's D-Bus library drops messages that do not fit the
    // socket's buffer, which the system's bus daemon does not.
    for (var from = 0; from < 200; from += 50) {
      await Future.wait([
        for (var i = from; i < from + 50; i++) device.send([i]),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    expect(received, [for (var i = 0; i < 200; i++) i]);
    await link.close();
  });

  test('writes in order, in pieces the radio takes', () async {
    await start();
    final device = await bluez.addRadio('RNode 0001', mac);
    device.writeDelay = const Duration(milliseconds: 5);
    final link = await serial.open(radio);
    final first = Uint8List.fromList(List.generate(50, (i) => i));

    await Future.wait([
      link.write(first),
      link.write(Uint8List.fromList([99])),
    ]);

    expect(device.writes, [
      first.sublist(0, 20),
      first.sublist(20, 40),
      first.sublist(40),
      [99],
    ]);
    await link.close();
  });

  test('closing sends what was written first, then disconnects', () async {
    await start();
    final device = await bluez.addRadio('RNode 0001', mac);
    device.writeDelay = const Duration(milliseconds: 20);
    final link = await serial.open(radio);

    unawaited(link.write(Uint8List.fromList([1, 2, 3])));
    await link.close();

    expect(device.writes, [
      [1, 2, 3],
    ]);
    expect(device.disconnects, 1);
  });

  test('ends the link when the radio is lost', () async {
    await start();
    final device = await bluez.addRadio('RNode 0001', mac);
    final link = await serial.open(radio);
    final done = link.incoming.drain<void>();

    await device.drop();

    await done.timeout(const Duration(seconds: 2));
    await expectLater(
      link.write(Uint8List.fromList([1])),
      says('The radio was disconnected'),
    );
    await link.close();
  });

  test('refuses a radio that is not paired', () async {
    await start();
    await bluez.addRadio('RNode 0001', mac, paired: false);
    await expectLater(
      serial.open(radio),
      says(
        "The radio is not paired. Pair it in the system's Bluetooth "
        'settings',
      ),
    );
  });

  for (final (name, setUp, message)
      in <(String, void Function(FakeRadio), String)>[
        (
          'cannot be reached',
          (r) => r.connectError = 'org.bluez.Error.Failed',
          'Could not reach the radio over Bluetooth',
        ),
        (
          'never answers',
          (r) => r.silent = true,
          'Could not reach the radio over Bluetooth',
        ),
        (
          'fails authentication',
          (r) => r.connectError = 'org.bluez.Error.AuthenticationFailed',
          "The radio is not paired. Pair it in the system's Bluetooth settings",
        ),
        (
          'will not let notifications start',
          (r) => r.notifyError = 'org.bluez.Error.NotPermitted',
          "The radio is not paired. Pair it in the system's Bluetooth settings",
        ),
      ]) {
    test('says why when the radio $name', () async {
      await start();
      setUp(await bluez.addRadio('RNode 0001', mac));
      await expectLater(serial.open(radio), says(message));
    });
  }

  test('says when the device has no RNode service', () async {
    await start();
    await bluez.addRadio('RNode 0001', mac, hasService: false);
    await expectLater(
      serial.open(radio),
      says('This device has no RNode Bluetooth service'),
    );
  });

  test('cancel ends an open under way', () async {
    await start();
    final device = await bluez.addRadio('RNode 0001', mac);
    device.silent = true;
    final opening = expectLater(
      serial.open(radio),
      throwsA(isA<ConnectionException>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));

    await serial.cancel();

    await opening.timeout(const Duration(milliseconds: 300));
    expect(device.disconnects, 1);
  });
}
