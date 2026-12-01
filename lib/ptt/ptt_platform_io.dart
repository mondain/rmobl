import '../audio/opus_voice_codec.dart';
import '../audio/voice_audio.dart';
import '../native/hdlc.dart';
import '../native/native_library.dart';
import '../native/ptt_node.dart';
import '../network/tcp_transport.dart';
import 'channel_identity_files.dart';
import 'channel_secret_store.dart';
import 'ptt_identity.dart';
import 'ptt_session.dart';

final _identity = PttIdentity(
  const ChannelSecretStore(),
  NativePttNode.newIdentity,
);

PttSession Function()? createPtt() {
  if (!hasNativeLibraries) return null;
  return () => PttSession(
    identity: _identity,
    identityFiles: const ChannelIdentityFiles(),
    messagingAddress: NativePttNode.messagingAddress,
    createNode: (identity, bitrate) =>
        NativePttNode(identity, bitrate: bitrate),
    connect: (host, port) => TcpTransport.connect(host, port, HdlcFraming()),
    audio: const ChannelVoiceAudio(),
    createCodec: OpusVoiceCodec.new,
  );
}
