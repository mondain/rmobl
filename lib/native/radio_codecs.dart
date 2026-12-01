import 'dart:typed_data';

import '../audio/radio_codec.dart';
import '../radio/radio_voice.dart';
import 'codec2.dart';
import 'opus.dart';

/// The coder for [voice], from the native libraries.
RadioCodec createRadioCodec(RadioVoice voice) => switch (voice) {
  RadioVoice.opus8 => _OpusRadioCodec(OpusProfile.radio8k),
  RadioVoice.opus6 => _OpusRadioCodec(OpusProfile.radio6k),
  RadioVoice.codec3200 => Codec2RadioCodec(Codec2(3200)),
  RadioVoice.codec2400 => Codec2RadioCodec(Codec2(2400)),
  RadioVoice.codec1600 => Codec2RadioCodec(Codec2(1600)),
  RadioVoice.codec1200 => Codec2RadioCodec(Codec2(1200)),
  RadioVoice.codec700 => Codec2RadioCodec(Codec2(700)),
};

class _OpusRadioCodec implements RadioCodec {
  _OpusRadioCodec(this._profile);

  final OpusProfile _profile;
  late final _encoder = OpusEncoder(_profile);
  bool _encoding = false;
  final _decoder = OpusDecoder();

  @override
  Uint8List? encode(Int16List frame) {
    _encoding = true;
    return _encoder.encode(frame);
  }

  @override
  List<Int16List> decode(Uint8List coded) => [_decoder.decode(coded)];

  @override
  List<Int16List> silence() => [Int16List(opusFrameSamples)];

  @override
  void close() {
    // Not made just to be closed.
    if (_encoding) _encoder.close();
    _decoder.close();
  }
}
