import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/audio/loopback.dart';
import 'package:rmobl/audio/voice_audio.dart';
import 'package:rmobl/audio/voice_codec.dart';
import 'package:rmobl/device/device_screen.dart';
import 'package:rmobl/device/loopback_card.dart';

class FakeAudio implements VoiceAudio {
  FakeAudio({this.permitted = true, this.grants = true});

  bool permitted;
  final bool grants;
  int captures = 0;
  bool capturing = false;
  StreamController<Int16List>? microphone;
  List<Int16List>? played;
  Completer<bool>? playing;

  @override
  Future<bool> hasMicrophonePermission() async => permitted;

  @override
  Future<bool> requestMicrophonePermission() async => permitted = grants;

  @override
  Stream<Int16List> capture() {
    final controller = StreamController<Int16List>(
      sync: true,
      onListen: () {
        captures++;
        capturing = true;
      },
      onCancel: () => capturing = false,
    );
    microphone = controller;
    return controller.stream;
  }

  @override
  Future<bool> play(List<Int16List> frames) {
    played = frames;
    return (playing = Completer<bool>()).future;
  }

  @override
  Future<void> stopPlayback() async => playing?.complete(false);

  // The loopback only plays whole recordings.
  @override
  Future<void> startPlayback() async => throw UnimplementedError();

  @override
  Future<void> write(Int16List frame) async => throw UnimplementedError();

  @override
  Future<bool> finishPlayback() async => throw UnimplementedError();

  void speak(int value) =>
      microphone!.add(Int16List(voiceFrameSamples)..[0] = value);
}

/// Keeps only the first sample of each frame.
class FakeCodec implements VoiceCodec {
  @override
  Int16List conceal() => Int16List(voiceFrameSamples);

  bool closed = false;

  @override
  Uint8List encode(Int16List frame) => Uint8List.fromList([frame[0]]);

  @override
  Int16List decode(Uint8List packet) =>
      Int16List(voiceFrameSamples)..[0] = packet[0];

  @override
  void close() => closed = true;
}

void main() {
  late FakeAudio audio;
  late FakeCodec codec;
  late Loopback loopback;

  setUp(() {
    audio = FakeAudio();
    codec = FakeCodec();
    loopback = Loopback(audio, () => codec);
  });

  test('records through the codec and then plays', () async {
    await loopback.record();
    expect(loopback.state, LoopbackState.recording);
    audio.speak(1);
    audio.speak(2);

    final done = loopback.stopAndPlay();
    await pumpEventQueue();
    expect(audio.capturing, isFalse);
    expect(audio.played!.map((frame) => frame[0]), [1, 2]);
    expect(codec.closed, isTrue);
    audio.playing!.complete(true);
    await done;

    expect(loopback.state, LoopbackState.idle);
    expect(loopback.message, 'Looped 2 frames through 2 Opus bytes.');
  });

  test('stops and plays by itself at the length limit', () async {
    await loopback.record();
    for (var i = 0; i < Loopback.maxFrames + 5; i++) {
      audio.speak(1);
    }
    await pumpEventQueue();

    expect(loopback.state, LoopbackState.playing);
    expect(audio.capturing, isFalse);
    expect(audio.played, hasLength(Loopback.maxFrames));
  });

  for (final grants in [true, false]) {
    test('a permission prompt (granted: $grants) never records', () async {
      audio = FakeAudio(permitted: false, grants: grants);
      loopback = Loopback(audio, () => codec);
      final request = loopback.record();
      // Showing the prompt takes the app out of the foreground.
      loopback.cancel();
      await request;

      expect(audio.captures, 0);
      expect(loopback.state, LoopbackState.idle);
      expect(loopback.message, contains(grants ? 'again' : 'denied'));
    });
  }

  test('cancel before the microphone starts keeps it off', () async {
    final request = loopback.record();
    loopback.cancel();
    await request;
    expect(audio.captures, 0);
  });

  test('cancel discards a recording without playing it', () async {
    await loopback.record();
    audio.speak(1);
    loopback.cancel();
    await pumpEventQueue();

    expect(audio.capturing, isFalse);
    expect(audio.played, isNull);
    expect(codec.closed, isTrue);
    expect(loopback.state, LoopbackState.idle);
  });

  test('the platform ending the stream discards the recording', () async {
    await loopback.record();
    await audio.microphone!.close();
    await pumpEventQueue();
    expect(loopback.state, LoopbackState.idle);
    expect(audio.played, isNull);
  });

  test('a microphone error is reported', () async {
    await loopback.record();
    audio.microphone!.addError(StateError('no microphone'));
    await pumpEventQueue();
    expect(loopback.message, 'Could not record.');
    expect(audio.capturing, isFalse);
  });

  test('cancel stops playback', () async {
    await loopback.record();
    audio.speak(1);
    final done = loopback.stopAndPlay();
    await pumpEventQueue();
    loopback.cancel();
    await done;
    expect(audio.playing!.isCompleted, isTrue);
    expect(loopback.state, LoopbackState.idle);
  });

  Future<void> showCard(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: DeviceScreen(
        sections: [LoopbackCard(audio: audio, createCodec: () => codec)],
      ),
    ),
  );

  testWidgets('opening the screen records nothing', (tester) async {
    await showCard(tester);
    expect(find.text('Record'), findsOneWidget);
    expect(audio.captures, 0);
  });

  testWidgets('leaving the foreground stops recording', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await showCard(tester);
    await tester.tap(find.text('Record'));
    await tester.pump();
    expect(audio.capturing, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(audio.capturing, isFalse);
    expect(find.text('Record'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('closing the screen stops recording', (tester) async {
    await showCard(tester);
    await tester.tap(find.text('Record'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(audio.capturing, isFalse);
    expect(codec.closed, isTrue);
  });

  test('PCM bytes are little-endian and need no alignment', () {
    final bytes = Uint8List.fromList([9, 0x34, 0x12, 0xff, 0xff]);
    final pcm = pcmFromBytes(Uint8List.sublistView(bytes, 1));
    expect(pcm, [0x1234, -1]);
    expect(pcmToBytes(pcm), [0x34, 0x12, 0xff, 0xff]);
  });
}
