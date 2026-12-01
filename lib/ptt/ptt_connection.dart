import '../network/packet_transport.dart';
import '../radio/radio_voice.dart';

/// How often push-to-talk repeats itself on a connection, and how long it waits.
class PttTiming {
  const PttTiming({
    required this.heartbeat,
    required this.silent,
    required this.askAgain,
    required this.answer,
  });

  /// How often peers are told this one is there.
  final Duration heartbeat;

  /// How long without hearing a peer before it is taken to be gone.
  final Duration silent;

  /// How often a caller asks again while it waits to be accepted.
  final Duration askAgain;

  /// How long a caller waits for an answer, so that it cannot hold the link.
  final Duration answer;

  static const server = PttTiming(
    heartbeat: Duration(seconds: 30),
    silent: Duration(seconds: 100),
    askAgain: Duration(seconds: 2),
    answer: Duration(seconds: 30),
  );

  /// Sparing, since air time is limited.
  static const radio = PttTiming(
    heartbeat: Duration(minutes: 5),
    silent: Duration(minutes: 16),
    askAgain: Duration(seconds: 10),
    answer: Duration(seconds: 90),
  );
}

/// A way for push-to-talk to reach the network.
class PttConnection {
  const PttConnection({
    required this.open,
    this.bitrate = 0,
    this.timing = PttTiming.server,
    this.radio = false,
    this.lostMessage = 'The connection closed.',
    this.abandon,
    this.voice,
    this.voiceDelay = Duration.zero,
    this.airtimeLimited = false,
  });

  /// Throws a [ConnectionException] when it can say why it failed.
  final Future<PacketTransport> Function() open;

  /// In bits per second, or 0 for a fast network.
  final int bitrate;
  final PttTiming timing;

  /// A radio codes voice for its settings, and takes time to let go of.
  final bool radio;
  final String lostMessage;

  /// Called when an [open] still under way is no longer wanted.
  final void Function()? abandon;

  /// How voice is coded on a radio, or null where its settings carry none.
  final VoicePlan? voice;

  /// About how far behind speech is heard on a radio.
  final Duration voiceDelay;

  /// Whether the operator entered an airtime limit for the radio.
  final bool airtimeLimited;
}
