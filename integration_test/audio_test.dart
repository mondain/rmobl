import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rmobl/audio/opus_voice_codec.dart';
import 'package:rmobl/audio/voice_audio.dart';

// Needs the microphone permission, which a test cannot grant itself. See the
// README. Without it these tests are skipped.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const audio = AndroidVoiceAudio();

  Future<bool> permitted() async {
    if (await audio.hasMicrophonePermission()) return true;
    markTestSkipped('RECORD_AUDIO is not granted');
    return false;
  }

  Future<List<Int16List>> record(int count) async {
    final frames = <Int16List>[];
    final enough = Completer<void>();
    final capture = audio.capture().listen((frame) {
      frames.add(frame);
      if (frames.length == count) enough.complete();
    }, onError: enough.completeError);
    await enough.future.timeout(const Duration(seconds: 15));
    await capture.cancel();
    return frames;
  }

  testWidgets('captures 20 ms frames and plays them through Opus', (_) async {
    if (!await permitted()) return;
    final codec = OpusVoiceCodec();
    addTearDown(codec.close);

    // Twice, to check that the microphone is released in between.
    for (var pass = 0; pass < 2; pass++) {
      final watch = Stopwatch()..start();
      final frames = await record(50);
      expect(watch.elapsed, greaterThan(const Duration(milliseconds: 500)));
      expect(
        frames.map((frame) => frame.length),
        everyElement(voiceFrameSamples),
      );

      final decoded = [
        for (final frame in frames.take(50)) codec.decode(codec.encode(frame)),
      ];
      expect(
        await audio.play(decoded).timeout(const Duration(seconds: 15)),
        isTrue,
      );
    }
  });

  testWidgets('playback can be stopped early', (_) async {
    final silence = List.generate(250, (_) => Int16List(voiceFrameSamples));
    final playing = audio.play(silence);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await audio.stopPlayback();
    expect(await playing.timeout(const Duration(seconds: 2)), isFalse);
  });
}
