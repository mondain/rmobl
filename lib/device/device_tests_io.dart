import 'dart:io';

import 'package:flutter/widgets.dart';

import '../audio/opus_voice_codec.dart';
import '../audio/voice_audio.dart';
import 'device_screen.dart';
import 'loopback_card.dart';

WidgetBuilder? builder() {
  if (!Platform.isAndroid) return null;
  return (_) => const DeviceScreen(
    sections: [
      LoopbackCard(audio: AndroidVoiceAudio(), createCodec: OpusVoiceCodec.new),
    ],
  );
}
