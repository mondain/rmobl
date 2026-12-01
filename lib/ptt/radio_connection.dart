import '../network/packet_transport.dart';
import '../radio/air.dart';
import '../radio/byte_link.dart';
import '../radio/radio_settings.dart';
import '../radio/radio_voice.dart';
import '../radio/rnode.dart';
import '../radio/rnode_transport.dart';
import 'ptt_connection.dart';

/// Push-to-talk over an RNode reached through [link], which is opened first.
/// [link] is told whether it is still wanted, and [cancel] is called when it is
/// given up before it has finished.
PttConnection radioConnection(
  Future<ByteLink> Function(bool Function() cancelled) link,
  RadioSettings settings, {
  Duration settle = const Duration(seconds: 2),
  Future<void> Function()? cancel,
}) {
  final bitrate = radioBitrate(settings);
  final voice = chooseVoice(settings);
  var abandoned = false;
  var linking = false;
  bool cancelled() => abandoned;
  return PttConnection(
    open: () async {
      abandoned = false;
      linking = true;
      final ByteLink opened;
      try {
        opened = await link(cancelled);
      } finally {
        linking = false;
      }
      if (abandoned) {
        // Nothing is sent on a link that is no longer wanted.
        await opened.close();
        throw const ConnectionException('Cancelled');
      }
      final radio = await RNode.start(
        opened,
        settings,
        settle: settle,
        cancelled: cancelled,
      );
      return RNodeTransport(radio, bitrate: bitrate);
    },
    abandon: () {
      abandoned = true;
      // An open link is left to RNode.start, which turns the radio off first.
      if (linking) cancel?.call().ignore();
    },
    bitrate: bitrate,
    timing: PttTiming.radio,
    radio: true,
    voice: voice,
    // A packet is heard once it is full and has crossed.
    voiceDelay: voice == null
        ? Duration.zero
        : bundleLength(voice) +
              radioPacketTime(settings, voice.frames * voice.voice.frameBytes),
    airtimeLimited:
        settings.airtimeShort != null || settings.airtimeLong != null,
    lostMessage: 'The radio was disconnected.',
  );
}
