import 'dart:typed_data';

/// What the two ends of a call tell each other.
sealed class CallMessage {
  const CallMessage();
}

class CallOffer extends CallMessage {
  const CallOffer();
}

/// The offer arrived, and the user is being asked.
class CallRinging extends CallMessage {
  const CallRinging();
}

class CallAnswer extends CallMessage {
  const CallAnswer();
}

class CallDecline extends CallMessage {
  const CallDecline();
}

/// Sent in place of audio while there is none to send.
class CallStillThere extends CallMessage {
  const CallStillThere();
}

/// One 20 ms Opus frame. [sequence] wraps at 65536.
class CallAudioFrame extends CallMessage {
  const CallAudioFrame(this.sequence, this.opus);
  final int sequence;
  final Uint8List opus;
}

/// How call messages travel on a link, so that another protocol can take the
/// place of RMobl's own.
abstract interface class CallSignaling {
  Uint8List encode(CallMessage message);

  /// Null when [payload] is not a call message.
  CallMessage? decode(Uint8List payload);
}

/// RMobl's own: a type byte, after push-to-talk's 1 to 5.
class RmoblCallSignaling implements CallSignaling {
  const RmoblCallSignaling();

  static const _offer = 6;
  static const _answer = 7;
  static const _decline = 8;
  static const _audio = 9;
  static const _ringing = 10;
  static const _stillThere = 11;

  @override
  Uint8List encode(CallMessage message) => Uint8List.fromList(switch (message) {
    CallOffer() => [_offer],
    CallAnswer() => [_answer],
    CallDecline() => [_decline],
    CallRinging() => [_ringing],
    CallStillThere() => [_stillThere],
    CallAudioFrame(:final sequence, :final opus) => [
      _audio,
      (sequence >> 8) & 0xff,
      sequence & 0xff,
      ...opus,
    ],
  });

  @override
  CallMessage? decode(Uint8List payload) {
    if (payload.isEmpty) return null;
    return switch (payload.first) {
      _offer => const CallOffer(),
      _answer => const CallAnswer(),
      _decline => const CallDecline(),
      _ringing => const CallRinging(),
      _stillThere => const CallStillThere(),
      _audio when payload.length > 3 => CallAudioFrame(
        payload[1] << 8 | payload[2],
        payload.sublist(3),
      ),
      _ => null,
    };
  }
}
