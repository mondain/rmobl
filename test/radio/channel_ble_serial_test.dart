import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/network/packet_transport.dart';
import 'package:rmobl/radio/channel_ble_serial.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('org.gregoire.rmobl/ble');
  const events = EventChannel('org.gregoire.rmobl/ble/data');
  const ble = ChannelBleSerial();
  const device = (id: 'CF:00:00:00:00:01', name: 'RNode 0001');
  final calls = <MethodCall>[];
  String? failure;
  String? writeFailure;
  MockStreamHandlerEventSink? sink;

  setUp(() {
    calls.clear();
    failure = null;
    writeFailure = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      if (call.method != 'write' && call.method != 'close') {
        if (failure != null) throw PlatformException(code: failure!);
      }
      if (call.method == 'write' && writeFailure != null) {
        throw PlatformException(code: writeFailure!);
      }
      if (call.method == 'list') {
        return [
          {'id': 'CF:00:00:00:00:01', 'name': 'RNode 0001'},
        ];
      }
      return null;
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, events) => sink = events),
    );
  });

  int count(String method) => calls.where((c) => c.method == method).length;

  Matcher says(String message) => throwsA(
    isA<ConnectionException>().having((e) => e.message, 'message', message),
  );

  test('lists the paired radios', () async {
    expect(await ble.list(), [device]);
  });

  test('names what is missing', () {
    expect(ble.missing, 'The radio is no longer paired');
    expect(
      ble.noneFound,
      "No paired RNode found. Pair it in the phone's Bluetooth settings.",
    );
  });

  group('on iOS', () {
    const iosBle = ChannelBleSerial(ios: true);

    test('names what is missing', () {
      expect(
        iosBle.missing,
        'The radio was not found. Check that it is on and nearby',
      );
      expect(
        iosBle.noneFound,
        'No RNode found. Check that it is on and nearby, then tap Refresh.',
      );
    });

    for (final (code, message) in [
      (
        'permission',
        'Bluetooth permission was refused. Allow it for RMobl in Settings',
      ),
      ('off', 'Bluetooth is off'),
      (
        'unpaired',
        'The radio did not pair. Check the PIN; if the radio was reset, '
            'forget it in Settings > Bluetooth',
      ),
      ('unreachable', 'Could not reach the radio over Bluetooth'),
      ('service', 'This device has no RNode Bluetooth service'),
    ]) {
      test('says why a radio did not open: $code', () async {
        failure = code;

        await expectLater(iosBle.open(device), says(message));
      });
    }
  });

  for (final (code, message) in [
    ('permission', 'Bluetooth permission was refused'),
    ('off', 'Bluetooth is off'),
    ('unsupported', 'This device has no Bluetooth LE'),
    (
      'unpaired',
      "The radio is not paired. Pair it in the phone's Bluetooth settings",
    ),
    ('unreachable', 'Could not reach the radio over Bluetooth'),
    ('service', 'This device has no RNode Bluetooth service'),
    ('open', 'Could not open the radio'),
  ]) {
    test('says why a radio did not open: $code', () async {
      failure = code;

      await expectLater(ble.open(device), says(message));
    });
  }

  for (final (code, message) in [
    ('off', 'Bluetooth is off'),
    ('permission', 'Bluetooth permission was refused'),
  ]) {
    test('says why the radios cannot be listed: $code', () async {
      failure = code;

      await expectLater(ble.list(), says(message));
    });
  }

  test('carries bytes both ways', () async {
    final link = await ble.open(device);
    final received = <List<int>>[];
    link.incoming.listen(received.add);
    await Future<void>.delayed(Duration.zero);

    sink!.success(Uint8List.fromList([1, 2]));
    await link.write(Uint8List.fromList([3]));
    await Future<void>.delayed(Duration.zero);

    expect(received, [
      [1, 2],
    ]);
    expect(calls.firstWhere((c) => c.method == 'open').arguments, {
      'id': 'CF:00:00:00:00:01',
    });
    expect(calls.firstWhere((c) => c.method == 'write').arguments, [3]);
    await link.close();
  });

  test('ends the incoming bytes when the radio is lost', () async {
    final link = await ble.open(device);
    final done = Completer<void>();
    link.incoming.listen((_) {}, onDone: done.complete);
    await Future<void>.delayed(Duration.zero);

    sink!.endOfStream();

    await done.future.timeout(const Duration(seconds: 1));
  });

  for (final code in ['gone', 'open']) {
    test('says the radio was lost when a write fails: $code', () async {
      final link = await ble.open(device);
      link.incoming.listen((_) {});
      writeFailure = code;

      await expectLater(
        link.write(Uint8List.fromList([1])),
        says('The radio was disconnected'),
      );
      await link.close();
    });
  }

  test('ends an open still under way by closing', () async {
    await ble.cancel();

    expect(calls.map((c) => c.method), ['close']);
  });

  test('closes once', () async {
    final link = await ble.open(device);
    link.incoming.listen((_) {});

    await link.close();
    await link.close();

    expect(count('close'), 1);
  });
}
