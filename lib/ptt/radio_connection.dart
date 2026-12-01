import '../radio/air.dart';
import '../radio/byte_link.dart';
import '../radio/radio_settings.dart';
import '../radio/radio_voice.dart';
import '../radio/rnode.dart';
import '../radio/rnode_transport.dart';
import 'ptt_connection.dart';

/// Push-to-talk over an RNode reached through [link], which is opened first.
PttConnection radioConnection(
  Future<ByteLink> Function() link,
  RadioSettings settings, {
  Duration settle = const Duration(seconds: 2),
}) {
  final bitrate = radioBitrate(settings);
  final voice = chooseVoice(settings);
  var abandoned = false;
  return PttConnection(
    open: () async {
      abandoned = false;
      final radio = await RNode.start(
        await link(),
        settings,
        settle: settle,
        cancelled: () => abandoned,
      );
      return RNodeTransport(radio, bitrate: bitrate);
    },
    abandon: () => abandoned = true,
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
