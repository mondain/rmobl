import 'dart:async';
import 'dart:typed_data';

import '../audio/call_device.dart';
import '../audio/voice_audio.dart';
import '../audio/voice_codec.dart';
import '../link/link_feature.dart';
import '../link/link_session.dart';
import 'call_signaling.dart';
import 'jitter_buffer.dart';

enum CallState { idle, calling, ringingBack, ringingIn, active }

/// A two-way voice call over the session's link.
class CallController implements LinkFeature {
  CallController(
    this._session, {
    required this._audio,
    required this._device,
    required this._createCodec,
    this._signaling = const RmoblCallSignaling(),
  });

  // In the session's quarter second ticks.
  static const _answerTicks = 120;
  static const _offerEvery = 8;
  static const _oldPeerTicks = 40;
  static const _silentTicks = 40;
  static const _stillThereEvery = 8;

  static const _noAnswer = 'No answer.';
  static const _declined = 'The call was declined.';
  static const _ended = 'The call ended.';
  static const _unsupported = 'The other device does not support calls.';
  static const _noMicrophone = 'Microphone permission denied.';
  static const _interrupted = 'The call ended: the audio was interrupted.';

  final LinkSession _session;
  final VoiceAudio _audio;
  final CallDevice _device;
  final VoiceCodec Function() _createCodec;
  final CallSignaling _signaling;

  CallState _state = CallState.idle;
  String? _peer;
  bool _muted = false;
  bool _speaker = false;
  bool _starting = false;
  bool _ringingSound = false;
  // Whether the ringing call is one this side was also placing.
  bool _calledToo = false;
  // Whether the link to the peer has come up.
  bool _linked = false;
  // Raised whenever a call ends, to abandon what was under way.
  int _call = 0;
  // Ticks in the present state, since the peer was heard, and since accept.
  int _ticks = 0;
  int _silence = 0;
  int? _sinceAccept;
  int _sequence = 0;
  StreamSubscription<Int16List>? _capture;
  VoiceCodec? _codec;
  JitterBuffer _received = JitterBuffer();
  Timer? _playout;

  CallState get state => _state;

  /// Who the call is with, while there is one.
  String? get peer => _peer;

  /// Of an answered call.
  Duration get duration => _state == CallState.active
      ? Duration(milliseconds: 250 * _ticks)
      : Duration.zero;

  bool get muted => _muted;

  set muted(bool value) {
    _muted = value;
    _session.notify();
  }

  bool get speaker => _speaker;

  set speaker(bool value) {
    _speaker = value;
    if (_state == CallState.active) _quietly(_device.setSpeaker(value));
    _session.notify();
  }

  /// Calls [destination].
  Future<void> start(String destination) async {
    final target = destination.toLowerCase();
    if (_starting ||
        _state != CallState.idle ||
        _session.state != PttState.connected ||
        target == _session.destination) {
      return;
    }
    if (_session.overRadio) return _say('Calls need a server connection.');
    _starting = true;
    final call = _call;
    final allowed = await _permitted();
    _starting = false;
    if (call != _call ||
        _state != CallState.idle ||
        _session.state != PttState.connected) {
      return;
    }
    if (!allowed) return _say(_noMicrophone);
    // Before there is a call, so that the end of another link is not its end.
    if (_session.linkPeer != null && _session.linkPeer != target) {
      _session.endLink();
    }
    // A caller not yet answered is let in: a second link would replace theirs.
    if (_session.caller == target) _session.accept(target);
    _enter(CallState.calling, target);
    _session.claimLink(this);
    if (_session.linkPeer == target &&
        (_session.stage == LinkStage.open ||
            _session.stage == LinkStage.waiting)) {
      linked();
    } else {
      _session.select(target);
    }
    _session.message = 'Calling';
    _session.notify();
  }

  /// Answers the call that is ringing.
  Future<void> answer() async {
    if (_state != CallState.ringingIn || _starting) return;
    _starting = true;
    final call = _call;
    final allowed = await _permitted();
    _starting = false;
    if (call != _call || _state != CallState.ringingIn) return;
    if (!allowed) {
      _send(const CallDecline());
      return _end(_noMicrophone);
    }
    _send(const CallAnswer());
    _session.openClaimed();
    _begin();
  }

  /// Turns down the call that is ringing.
  void decline() {
    if (_state != CallState.ringingIn) return;
    _send(const CallDecline());
    _end(_ended);
  }

  /// Ends the call, or gives up placing it.
  void hangUp() {
    if (_state != CallState.idle) _end(_ended);
  }

  @override
  bool? payload(Uint8List data) {
    final message = _signaling.decode(data);
    if (message == null) {
      // Older versions know only push-to-talk, and accept a caller as that.
      if (_state == CallState.calling && data.first == pttAccept) {
        _sinceAccept ??= 0;
      }
      return null;
    }
    if (_state == CallState.idle) {
      if (message is! CallOffer) return false;
      if (_session.overRadio) {
        _send(const CallDecline());
        return false;
      }
      _ring();
      return true;
    }
    _silence = 0;
    switch (message) {
      case CallOffer():
        if (_state == CallState.ringingIn) {
          _send(const CallRinging());
        } else if (_state == CallState.active) {
          _send(const CallAnswer());
        } else {
          // Both called at once: this side is asked, as for any call, and
          // remembers that it called.
          _stopRinging();
          _ring();
          _calledToo = true;
        }
      case CallRinging():
        _sinceAccept = null;
        if (_state == CallState.calling) {
          _state = CallState.ringingBack;
          _ringingSound = true;
          _quietly(_device.ringBack());
          _session.message = 'Ringing';
        }
      case CallAnswer():
        if (_state == CallState.calling ||
            _state == CallState.ringingBack ||
            (_state == CallState.ringingIn && _calledToo)) {
          _session.openClaimed();
          _begin();
        }
      case CallDecline():
        if (_state != CallState.ringingIn) _end(_declined);
      case CallAudioFrame(:final sequence, :final opus):
        if (_state == CallState.active) _received.add(sequence, opus);
        return false;
      case CallStillThere():
        return false;
    }
    return true;
  }

  @override
  void linked() {
    if (_state != CallState.calling || _session.linkPeer != _peer) return;
    _linked = true;
    _session.claimLink(this);
    _send(const CallOffer());
  }

  @override
  void tick() {
    if (_state == CallState.idle) return;
    _ticks++;
    switch (_state) {
      case CallState.calling || CallState.ringingBack:
        final since = _sinceAccept;
        if (since != null) {
          _sinceAccept = since + 1;
          if (since + 1 >= _oldPeerTicks) return _end(_unsupported);
        }
        if (_ticks >= _answerTicks) return _end(_noAnswer);
        if (_linked && _ticks % _offerEvery == 0) _send(const CallOffer());
      case CallState.ringingIn:
        if (_ticks >= _answerTicks) _end(_ended);
      case CallState.active:
        if (++_silence >= _silentTicks) return _end(_ended);
        if (_muted && _ticks % _stillThereEvery == 0) {
          _send(const CallStillThere());
        }
        // The time shown.
        if (_ticks % 4 == 0) _session.notify();
      case CallState.idle:
        break;
    }
  }

  @override
  void disconnecting() => hangUp();

  @override
  void ended() {
    // Before the link is up, another attempt may still make it.
    final waiting =
        _state == CallState.idle || (_state == CallState.calling && !_linked);
    if (!waiting) return _end(_ended, closeLink: false);
    // The session forgets the claim with the link; the call still has it.
    if (_state == CallState.calling) _session.claimLink(this);
  }

  @override
  void dropped() {
    if (_state != CallState.idle) _end(_ended, closeLink: false);
  }

  void _enter(CallState state, String peer) {
    _state = state;
    _peer = peer;
    _ticks = _silence = _sequence = 0;
    _sinceAccept = null;
    _muted = _speaker = _linked = _calledToo = false;
  }

  void _ring() {
    _enter(CallState.ringingIn, _session.linkPeer!);
    _linked = true;
    _session.claimLink(this);
    _send(const CallRinging());
    _ringingSound = true;
    _quietly(_device.ring());
    _session.message = 'Incoming call';
  }

  /// Both ends have agreed: audio runs until the call ends.
  void _begin() {
    final call = _call;
    _stopRinging();
    _state = CallState.active;
    _ticks = _silence = 0;
    _sinceAccept = null;
    _session.message = 'In a call';
    _session.notify();
    _received = JitterBuffer();
    _playout = Timer.periodic(
      const Duration(milliseconds: 20),
      (_) => _playFrame(),
    );
    unawaited(_startAudio(call));
  }

  Future<void> _startAudio(int call) async {
    try {
      await _device.startCall();
      if (call != _call) return;
      _codec = _createCodec();
      await _audio.startPlayback();
      if (call != _call) return;
      _capture = _audio.capture().listen(
        _sendFrame,
        onError: (Object _) => _end(_interrupted),
        onDone: () => _end(_interrupted),
      );
    } catch (_) {
      if (call == _call) _end(_interrupted);
    }
  }

  void _sendFrame(Int16List frame) {
    final codec = _codec;
    if (_state != CallState.active || codec == null || _muted) return;
    _send(CallAudioFrame(_sequence, codec.encode(frame)));
    _sequence = (_sequence + 1) & 0xffff;
  }

  void _playFrame() {
    final codec = _codec;
    final frame = codec == null ? null : _received.next();
    if (frame == null) return;
    final packet = frame.packet;
    try {
      _quietly(
        _audio.write(packet == null ? codec!.conceal() : codec!.decode(packet)),
      );
    } catch (_) {
      // A packet that does not decode is dropped.
    }
  }

  void _send(CallMessage message) => _session.send(_signaling.encode(message));

  void _end(String message, {bool closeLink = true}) {
    if (_state == CallState.idle) return;
    _call++;
    _state = CallState.idle;
    _peer = null;
    _stopRinging();
    _playout?.cancel();
    _playout = null;
    final capture = _capture;
    _capture = null;
    if (capture != null) _quietly(capture.cancel());
    if (_codec != null) _quietly(_audio.stopPlayback());
    _codec?.close();
    _codec = null;
    _quietly(_device.endCall());
    if (closeLink) _session.endLink();
    _session.message = message;
    _session.notify();
  }

  void _stopRinging() {
    if (!_ringingSound) return;
    _ringingSound = false;
    _quietly(_device.stopRinging());
  }

  Future<bool> _permitted() async {
    try {
      return await _audio.hasMicrophonePermission() ||
          await _audio.requestMicrophonePermission();
    } catch (_) {
      return false;
    }
  }

  void _say(String message) {
    _session.message = message;
    _session.notify();
  }

  // Sound and screen requests fail when the app is not in the foreground.
  void _quietly(Future<Object?> future) =>
      unawaited(future.then<void>((_) {}, onError: (Object _) {}));
}
