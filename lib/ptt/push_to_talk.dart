import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../audio/radio_codec.dart';
import '../audio/voice_audio.dart';
import '../audio/voice_codec.dart';
import '../link/link_feature.dart';
import '../link/link_session.dart';
import '../radio/radio_voice.dart';
import 'ptt_node.dart';

/// Audio is followed by one Opus packet.
const pttAudio = 1;
const pttEnd = 2;

/// Voice over a radio: the mode, the press, the packet's number within it and
/// then coded frames. [pttEnd] over a radio is followed by the press.
const pttBundle = 5;

/// Packets the radio has yet to take beyond which voice is dropped.
const _mostWaiting = 2;

/// Live half-duplex voice over a link: over a radio, several frames share a
/// packet. The microphone runs only between [startTalking] and [stopTalking].
class PushToTalk implements LinkFeature {
  PushToTalk(
    this._link, {
    required this._audio,
    required this._createCodec,
    required this._createRadioCodec,
  });

  final LinkSession _link;
  final VoiceAudio _audio;
  final VoiceCodec Function() _createCodec;
  final RadioCodec Function(RadioVoice) _createRadioCodec;

  // Raised to abandon an attempt to talk.
  int _talk = 0;

  /// How long without audio ends a transmission whose end marker was lost.
  static const _silence = Duration(milliseconds: 500);

  StreamSubscription<Int16List>? _capture;
  VoiceCodec? _encoder;
  VoiceCodec? _decoder;
  Timer? _silenceTimer;

  // The press being sent over radio: its number, the frames gathered for the
  // next packet and that packet's number.
  RadioCodec? _radioEncoder;
  bool _fallingBehind = false;
  final _frames = <Uint8List>[];
  int _press = 0;
  int _sequence = 0;

  // The press heard over radio, how far it got, and the last one that ended.
  RadioCodec? _radioDecoder;
  int? _heardPress;
  int _heardSequence = 0;
  int? _endedPress;
  bool get talking => _capture != null;

  /// Whether voice being spoken is dropped because the radio is behind.
  bool get fallingBehind => talking && _fallingBehind;
  bool get receiving => _decoder != null || _radioDecoder != null;

  @override
  bool? payload(Uint8List data) {
    if (data[0] != pttAudio && data[0] != pttEnd && data[0] != pttBundle) {
      return null;
    }
    if (_link.stage != LinkStage.open) return false;
    return _link.via.radio ? _receivedBundle(data) : _received(data);
  }

  @override
  void tick() {}

  @override
  void linked() {}

  @override
  void disconnecting() {
    stopTalking();
    _stopPlayback();
  }

  @override
  void ended() {
    _stopCapture();
    _stopPlayback();
    // Another link numbers its presses afresh.
    _heardPress = _endedPress = null;
  }

  @override
  void dropped() {
    _talk++;
    ended();
  }

  Future<void> startTalking() async {
    if (_link.overRadio && _link.noVoice) {
      _link.message = 'Voice is not available at these settings.';
      _link.notify();
      return;
    }
    if (!_canTalk) return;
    final talk = ++_talk;
    try {
      if (!await _audio.hasMicrophonePermission()) {
        final granted = await _audio.requestMicrophonePermission();
        // The prompt interrupts the press, so wait for another one.
        _link.message = granted
            ? 'Microphone allowed. Hold to talk again.'
            : 'Microphone permission denied.';
        _link.notify();
        return;
      }
      if (talk != _talk || !_canTalk) return;
      if (_link.via.voice case final plan? when _link.via.radio) {
        _radioEncoder = _createRadioCodec(plan.voice);
        _press = (_press + 1) & 0xff;
        _sequence = 0;
        _frames.clear();
        _fallingBehind = false;
      } else {
        _encoder = _createCodec();
      }
      _capture = _audio.capture().listen(
        _sendFrame,
        onError: (Object _) {
          stopTalking();
          _link.message = 'Could not record.';
          _link.notify();
        },
        onDone: stopTalking,
      );
      _link.message = 'Ready to talk';
      _link.notify();
    } catch (_) {
      _stopCapture();
      _link.message = 'Could not record.';
      _link.notify();
    }
  }

  bool get _canTalk => _link.linkedPeer != null && !talking && !receiving;

  void _sendFrame(Int16List frame) {
    if (_radioEncoder case final radio?) {
      final coded = radio.encode(frame);
      if (coded == null) return;
      _frames.add(coded);
      if (_frames.length >= _link.via.voice!.frames) _link.run(_sendBundle);
      return;
    }
    final encoder = _encoder;
    if (encoder == null) return;
    _link.run((node) {
      node.send(Uint8List.fromList([pttAudio, ...encoder.encode(frame)]));
    });
  }

  void stopTalking() {
    _talk++;
    if (!talking) return;
    final radio = _radioEncoder != null;
    if (radio && _frames.isNotEmpty) _link.run(_sendBundle);
    _stopCapture();
    _link.run(
      (node) => node.send(Uint8List.fromList([pttEnd, if (radio) _press])),
    );
    _link.notify();
  }

  /// Sends the frames gathered, unless the radio has fallen behind: late voice
  /// is worse than a gap.
  void _sendBundle(PttNode node) {
    final voice = _link.via.voice!.voice;
    final sequence = _sequence;
    _sequence = (_sequence + 1) & 0xff;
    if (_link.waitingPackets >= _mostWaiting) {
      _frames.clear();
      _link.message = 'The radio cannot keep up.';
      _fallingBehind = true;
      _link.notify();
      return;
    }
    if (_fallingBehind) {
      _fallingBehind = false;
      _link.message = 'Ready to talk';
      _link.notify();
    }
    node.send(
      Uint8List.fromList([
        pttBundle,
        voice.id,
        _press,
        sequence,
        for (final frame in _frames) ...frame,
      ]),
    );
    _frames.clear();
  }

  void _stopCapture() {
    final capture = _capture;
    if (capture == null) return;
    _capture = null;
    unawaited(capture.cancel().catchError((Object _) {}));
    _encoder?.close();
    _encoder = null;
    _radioEncoder?.close();
    _radioEncoder = null;
    _frames.clear();
  }

  /// Returns true if receiving started or ended.
  bool _received(Uint8List data) {
    if (data[0] == pttEnd) return _finishPlayback();
    if (data[0] != pttAudio || data.length < 2 || talking) return false;
    final started = !receiving;
    if (started) {
      _decoder = _createCodec();
      _ignoreErrors(_audio.startPlayback());
    }
    _silenceTimer?.cancel();
    _silenceTimer = Timer(_silence, () {
      if (_finishPlayback()) _link.notify();
    });
    try {
      _ignoreErrors(_audio.write(_decoder!.decode(data.sublist(1))));
    } catch (_) {
      // A packet that does not decode is dropped.
    }
    return started;
  }

  /// Returns true if receiving started or ended.
  bool _receivedBundle(Uint8List data) {
    if (data[0] == pttEnd) {
      if (data.length < 2) return false;
      _endedPress = data[1];
      return data[1] == _heardPress && _finishPlayback();
    }
    if (data[0] != pttBundle || data.length < 5 || talking) return false;
    final voice = RadioVoice.of(data[1]);
    final size = data.length - 4;
    if (voice == null || size % voice.frameBytes != 0) return false;
    final press = data[2];
    final sequence = data[3];
    if (press == _endedPress) return false;
    // Numbers wrap, so the nearer way round tells which came first.
    int ahead(int from, int to) => (to - from) & 0xff;
    final heard = _heardPress;
    if (heard != null && press != heard) {
      if (ahead(heard, press) >= 128) return false;
      _releaseDecoder();
    } else if (heard != null) {
      final step = ahead(_heardSequence, sequence);
      if (step == 0 || step >= 128) return false;
    }
    final started = !receiving;
    final count = size ~/ voice.frameBytes;
    try {
      final decoder = _radioDecoder ??= _createRadioCodec(voice);
      if (started) _ignoreErrors(_audio.startPlayback());
      // Silence for what was lost, so that speech keeps its time.
      final lost = started || press != heard
          ? 0
          : ahead(_heardSequence, sequence) - 1;
      for (var i = 0; i < min(lost, 3) * count; i++) {
        decoder.silence().forEach(_play);
      }
      for (var at = 4; at < data.length; at += voice.frameBytes) {
        decoder
            .decode(Uint8List.sublistView(data, at, at + voice.frameBytes))
            .forEach(_play);
      }
    } catch (_) {
      // A packet that does not decode is dropped.
    }
    _heardPress = press;
    _heardSequence = sequence;
    if (_radioDecoder == null) return false;
    var length = Duration(milliseconds: count * voice.frameMs);
    if (_link.via.voice case final plan? when bundleLength(plan) > length) {
      length = bundleLength(plan);
    }
    _silenceTimer?.cancel();
    _silenceTimer = Timer(length * 2 + const Duration(seconds: 1), () {
      if (_finishPlayback()) _link.notify();
    });
    return started;
  }

  void _play(Int16List frame) => _ignoreErrors(_audio.write(frame));

  bool _finishPlayback() {
    if (!receiving) return false;
    _releaseDecoder();
    _ignoreErrors(_audio.finishPlayback());
    return true;
  }

  void _stopPlayback() {
    if (!receiving) return;
    _releaseDecoder();
    _ignoreErrors(_audio.stopPlayback());
  }

  void _releaseDecoder() {
    _silenceTimer?.cancel();
    _silenceTimer = null;
    _decoder?.close();
    _decoder = null;
    _radioDecoder?.close();
    _radioDecoder = null;
  }

  // Playback fails when the app is not in the foreground.
  void _ignoreErrors(Future<Object?> future) =>
      unawaited(future.then<void>((_) {}, onError: (Object _) {}));
}
