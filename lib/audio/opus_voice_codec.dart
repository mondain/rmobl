import 'dart:typed_data';

import '../native/opus.dart';
import 'voice_codec.dart';

/// An Opus encoder and decoder pair for the local loopback.
class OpusVoiceCodec implements VoiceCodec {
  OpusVoiceCodec();

  final _encoder = OpusEncoder();
  final _decoder = OpusDecoder();

  @override
  Uint8List encode(Int16List frame) => _encoder.encode(frame);

  @override
  Int16List decode(Uint8List packet) => _decoder.decode(packet);

  @override
  Int16List conceal() => _decoder.decode(null);

  @override
  void close() {
    _encoder.close();
    _decoder.close();
  }
}
