import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'voice_audio.dart';
import 'voice_codec.dart';

enum LoopbackState { idle, starting, recording, playing }

/// Records the microphone through the codec, then plays the result. Nothing is
/// stored or sent, and playing only after recording avoids feedback.
class Loopback extends ChangeNotifier {
  Loopback(this._audio, this._createCodec);

  /// 10 seconds of 20 ms frames.
  static const maxFrames = 500;

  final VoiceAudio _audio;
  final VoiceCodec Function() _createCodec;

  LoopbackState _state = LoopbackState.idle;
  String _message = '';
  // Raised to abandon whatever is in progress.
  int _generation = 0;
  StreamSubscription<Int16List>? _capture;
  VoiceCodec? _codec;
  final _packets = <Uint8List>[];
  bool _disposed = false;

  LoopbackState get state => _state;
  String get message => _message;

  Future<void> record() async {
    if (_state != LoopbackState.idle) return;
    final generation = ++_generation;
    _set(LoopbackState.starting, '');
    try {
      if (!await _audio.hasMicrophonePermission()) {
        final granted = await _audio.requestMicrophonePermission();
        // The prompt takes the app out of the foreground, so ask for another
        // press instead of starting the microphone on its own.
        _set(
          LoopbackState.idle,
          granted
              ? 'Microphone allowed. Select Record again.'
              : 'Microphone permission denied.',
        );
        return;
      }
      if (generation != _generation) return;
      _codec = _createCodec();
      _packets.clear();
      _capture = _audio.capture().listen(
        _encode,
        onError: (Object _) => _fail('Could not record.'),
        onDone: cancel,
      );
      _set(LoopbackState.recording, 'Recording');
    } catch (_) {
      _fail('Could not record.');
    }
  }

  void _encode(Int16List frame) {
    if (_state != LoopbackState.recording) return;
    try {
      _packets.add(_codec!.encode(frame));
    } catch (_) {
      _fail('Could not encode the recording.');
      return;
    }
    if (_packets.length >= maxFrames) unawaited(stopAndPlay());
  }

  Future<void> stopAndPlay() async {
    if (_state != LoopbackState.recording) return;
    final generation = _generation;
    _set(LoopbackState.playing, 'Playing');
    try {
      await _stopCapture();
      if (generation != _generation) return;
      final codec = _codec!;
      final frames = [for (final packet in _packets) codec.decode(packet)];
      final bytes = _packets.fold(0, (sum, packet) => sum + packet.length);
      _release();
      final completed = frames.isEmpty || await _audio.play(frames);
      if (generation != _generation) return;
      _set(
        LoopbackState.idle,
        completed
            ? 'Looped ${frames.length} frames through $bytes Opus bytes.'
            : 'Playback stopped.',
      );
    } catch (_) {
      if (generation == _generation) _fail('Could not play the recording.');
    }
  }

  /// Stops the microphone and speaker and discards the recording.
  void cancel() {
    if (_state == LoopbackState.idle) return;
    _abandon();
    _set(LoopbackState.idle, 'Stopped.');
  }

  void _fail(String message) {
    _abandon();
    _set(LoopbackState.idle, message);
  }

  void _abandon() {
    _generation++;
    final playing = _state == LoopbackState.playing;
    unawaited(_stopCapture().catchError((Object _) {}));
    if (playing) {
      unawaited(_audio.stopPlayback().catchError((Object _) {}));
    }
    _release();
  }

  Future<void> _stopCapture() async {
    final capture = _capture;
    _capture = null;
    await capture?.cancel();
  }

  void _release() {
    _codec?.close();
    _codec = null;
    _packets.clear();
  }

  void _set(LoopbackState state, String message) {
    if (_disposed) return;
    _state = state;
    _message = message;
    notifyListeners();
  }

  @override
  void dispose() {
    _abandon();
    _disposed = true;
    super.dispose();
  }
}
