import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/audio/voice_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('call methods reach the channel', () async {
    const channel = MethodChannel('org.gregoire.rmobl/audio');
    final calls = <List<Object?>>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add([call.method, call.arguments]);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const device = ChannelVoiceAudio();

    await device.startCall();
    await device.setSpeaker(true);
    await device.endCall();
    await device.ring();
    await device.ringBack();
    await device.stopRinging();

    expect(calls, [
      ['callStart', null],
      ['callSpeaker', true],
      ['callEnd', null],
      ['ringStart', null],
      ['ringBackStart', null],
      ['ringStop', null],
    ]);
  });
}
