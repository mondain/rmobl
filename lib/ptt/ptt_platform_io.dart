import 'dart:io';

import '../audio/opus_voice_codec.dart';
import '../audio/voice_audio.dart';
import '../native/hdlc.dart';
import '../native/ptt_node.dart';
import '../network/tcp_transport.dart';
import 'android_identity_files.dart';
import 'android_secret_store.dart';
import 'ptt_identity.dart';
import 'ptt_session.dart';

final _identity = PttIdentity(
  const AndroidSecretStore(),
  NativePttNode.newIdentity,
);

PttSession Function()? createPtt() {
  if (!Platform.isAndroid) return null;
  return () => PttSession(
    identity: _identity,
    identityFiles: const AndroidIdentityFiles(),
    messagingAddress: NativePttNode.messagingAddress,
    createNode: NativePttNode.new,
    connect: (host, port) => TcpTransport.connect(host, port, HdlcFraming()),
    audio: const AndroidVoiceAudio(),
    createCodec: OpusVoiceCodec.new,
  );
}
