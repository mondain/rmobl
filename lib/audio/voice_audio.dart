import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'call_device.dart';

/// One 20 ms frame of mono 16 kHz audio.
const voiceFrameSamples = 320;

/// Microphone and speaker access for mono 16-bit PCM at 16 kHz.
abstract interface class VoiceAudio {
  Future<bool> hasMicrophonePermission();

  /// Shows the system permission prompt if needed.
  Future<bool> requestMicrophonePermission();

  /// Listening starts the microphone and cancelling stops it. The stream ends
  /// when the app leaves the foreground.
  Stream<Int16List> capture();

  /// Plays [frames]. Returns false if playback was stopped early.
  Future<bool> play(List<Int16List> frames);

  /// Starts playing audio that arrives over time, replacing any playback.
  Future<void> startPlayback();

  Future<void> write(Int16List frame);

  /// Plays out what was written. Returns false if playback was stopped early.
  Future<bool> finishPlayback();

  Future<void> stopPlayback();
}

/// Talks to VoiceAudio.kt on Android and VoiceAudio.swift on iOS.
class ChannelVoiceAudio implements VoiceAudio, CallDevice {
  const ChannelVoiceAudio();

  static const _methods = MethodChannel('org.gregoire.rmobl/audio');
  static const _frames = EventChannel('org.gregoire.rmobl/audio/capture');

  @override
  Future<bool> hasMicrophonePermission() async =>
      await _methods.invokeMethod<bool>('hasPermission') ?? false;

  @override
  Future<bool> requestMicrophonePermission() async =>
      await _methods.invokeMethod<bool>('requestPermission') ?? false;

  @override
  Stream<Int16List> capture() => _frames.receiveBroadcastStream().map(
    (frame) => pcmFromBytes(frame as Uint8List),
  );

  @override
  Future<bool> play(List<Int16List> frames) async {
    await startPlayback();
    for (final frame in frames) {
      await write(frame);
    }
    return finishPlayback();
  }

  @override
  Future<void> startPlayback() => _methods.invokeMethod<void>('playbackStart');

  @override
  Future<void> write(Int16List frame) =>
      _methods.invokeMethod<void>('playbackWrite', pcmToBytes(frame));

  @override
  Future<bool> finishPlayback() async =>
      await _methods.invokeMethod<bool>('playbackFinish') ?? false;

  @override
  Future<void> stopPlayback() => _methods.invokeMethod<void>('playbackStop');

  @override
  Future<void> startCall() => _methods.invokeMethod<void>('callStart');

  @override
  Future<void> setSpeaker(bool on) =>
      _methods.invokeMethod<void>('callSpeaker', on);

  @override
  Future<void> endCall() => _methods.invokeMethod<void>('callEnd');

  @override
  Future<void> ring() => _methods.invokeMethod<void>('ringStart');

  @override
  Future<void> ringBack() => _methods.invokeMethod<void>('ringBackStart');

  @override
  Future<void> stopRinging() => _methods.invokeMethod<void>('ringStop');
}

/// Android's 16-bit PCM is little-endian on every supported ABI. These copy, so
/// the input needs no particular alignment.
Int16List pcmFromBytes(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final pcm = Int16List(bytes.length ~/ 2);
  for (var i = 0; i < pcm.length; i++) {
    pcm[i] = data.getInt16(i * 2, Endian.little);
  }
  return pcm;
}

Uint8List pcmToBytes(Int16List pcm) {
  final data = ByteData(pcm.length * 2);
  for (var i = 0; i < pcm.length; i++) {
    data.setInt16(i * 2, pcm[i], Endian.little);
  }
  return data.buffer.asUint8List();
}
