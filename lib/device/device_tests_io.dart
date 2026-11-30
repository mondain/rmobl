import 'dart:io';

import 'package:flutter/widgets.dart';

import '../audio/opus_voice_codec.dart';
import '../audio/voice_audio.dart';
import '../native/hdlc.dart';
import '../network/native_announce_node.dart';
import '../network/tcp_transport.dart';
import 'device_screen.dart';
import 'loopback_card.dart';
import 'network_card.dart';

WidgetBuilder? builder() {
  if (!Platform.isAndroid) return null;
  return (_) => const DeviceScreen(
    sections: [
      LoopbackCard(audio: AndroidVoiceAudio(), createCodec: OpusVoiceCodec.new),
      NetworkCard(node: NativeAnnounceNode(), connect: _connectTcp),
    ],
  );
}

Future<TcpTransport> _connectTcp(String host, int port) =>
    TcpTransport.connect(host, port, HdlcFraming());
