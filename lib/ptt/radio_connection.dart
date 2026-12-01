import '../radio/air.dart';
import '../radio/byte_link.dart';
import '../radio/radio_settings.dart';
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
  return PttConnection(
    open: () async {
      final radio = await RNode.start(await link(), settings, settle: settle);
      return RNodeTransport(radio, bitrate: bitrate);
    },
    bitrate: bitrate,
    timing: PttTiming.radio,
    radio: true,
    lostMessage: 'The radio was disconnected.',
  );
}
