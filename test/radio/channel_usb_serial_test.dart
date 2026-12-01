import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/network/packet_transport.dart';
import 'package:rmobl/radio/channel_usb_serial.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('org.gregoire.rmobl/usb');
  const events = EventChannel('org.gregoire.rmobl/usb/data');
  const usb = ChannelUsbSerial();
  const device = (id: '7', name: 'T-Echo');
  final calls = <MethodCall>[];
  String? failure;
  MockStreamHandlerEventSink? sink;

  setUp(() {
    calls.clear();
    failure = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      if (call.method == 'list') {
        return [
          {'id': 7, 'name': 'T-Echo'},
        ];
      }
      if (call.method == 'open' && failure != null) {
        throw PlatformException(code: failure!);
      }
      return null;
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, events) => sink = events),
    );
  });

  int count(String method) => calls.where((c) => c.method == method).length;

  test('names what is missing', () {
    expect(usb.missing, 'The USB device is no longer attached');
  });

  test('lists the devices', () async {
    expect(await usb.list(), [device]);
  });

  for (final (code, message) in [
    ('gone', 'The USB device is no longer attached'),
    ('permission', 'USB permission was refused'),
    ('driver', 'This USB device is not supported'),
    ('open', 'Could not open the USB device'),
  ]) {
    test('says why a device did not open: $code', () async {
      failure = code;

      await expectLater(
        usb.open(device),
        throwsA(
          isA<ConnectionException>().having(
            (e) => e.message,
            'message',
            message,
          ),
        ),
      );
    });
  }

  test('carries bytes both ways', () async {
    final link = await usb.open(device);
    final received = <List<int>>[];
    link.incoming.listen(received.add);
    await Future<void>.delayed(Duration.zero);

    sink!.success(Uint8List.fromList([1, 2]));
    await link.write(Uint8List.fromList([3]));
    await Future<void>.delayed(Duration.zero);

    expect(received, [
      [1, 2],
    ]);
    expect(calls.firstWhere((c) => c.method == 'open').arguments, {'id': 7});
    expect(calls.firstWhere((c) => c.method == 'write').arguments, [3]);
    await link.close();
  });

  test('ends the incoming bytes when the device is lost', () async {
    final link = await usb.open(device);
    final done = Completer<void>();
    link.incoming.listen((_) {}, onDone: done.complete);
    await Future<void>.delayed(Duration.zero);

    sink!.endOfStream();

    await done.future.timeout(const Duration(seconds: 1));
    await link.close();
  });

  test('closes the device once', () async {
    final link = await usb.open(device);
    link.incoming.listen((_) {});

    await link.close();
    await link.close();

    expect(count('close'), 1);
  });
}
