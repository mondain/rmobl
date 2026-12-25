import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/network/packet_transport.dart';
import 'package:rmobl/radio/channel_usb_serial.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<String> openFailing(String code) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('org.gregoire.rmobl/usb'),
          (_) async => throw PlatformException(code: code),
        );
    try {
      await const ChannelUsbSerial().open((id: '1', name: 'T-Echo'));
    } on ConnectionException catch (error) {
      return error.message;
    }
    return 'opened';
  }

  test('says how to get access to the port on Linux', () async {
    expect(await openFailing('access'), contains('dialout'));
  });

  test('says when another program has the port', () async {
    expect(await openFailing('busy'), contains('Another program'));
  });
}
