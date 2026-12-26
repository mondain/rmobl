import '../audio/call_device.dart';
import '../audio/radio_codec.dart';
import '../audio/voice_audio.dart';
import '../audio/voice_codec.dart';
import '../call/call_controller.dart';
import '../link/link_session.dart';
import '../radio/radio_voice.dart';
import 'push_to_talk.dart';

export '../link/link_session.dart';
export 'push_to_talk.dart' show pttAudio, pttBundle, pttEnd;

/// What the screen uses: the link session with push-to-talk on it.
class PttSession extends LinkSession {
  PttSession({
    required super.identity,
    required super.identityFiles,
    required super.stamp,
    required super.messagingAddress,
    required super.createNode,
    required super.connect,
    required VoiceAudio audio,
    required VoiceCodec Function() createCodec,
    required RadioCodec Function(RadioVoice) createRadioCodec,
    CallDevice? callDevice,
    super.messaging,
  }) {
    // Ahead of push-to-talk, to see a call's messages first.
    if (callDevice == null) {
      calls = null;
    } else {
      attach(
        calls = CallController(
          this,
          audio: audio,
          device: callDevice,
          createCodec: createCodec,
        ),
      );
    }
    attach(
      _talk = PushToTalk(
        this,
        audio: audio,
        createCodec: createCodec,
        createRadioCodec: createRadioCodec,
      ),
    );
  }

  static const maxPeers = LinkSession.maxPeers;

  late final PushToTalk _talk;

  /// Null where the platform has no call audio.
  late final CallController? calls;

  bool get talking => _talk.talking;

  /// Whether voice being spoken is dropped because the radio is behind.
  bool get fallingBehind => _talk.fallingBehind;

  bool get receiving => _talk.receiving;

  Future<void> startTalking() => _talk.startTalking();

  void stopTalking() => _talk.stopTalking();
}
