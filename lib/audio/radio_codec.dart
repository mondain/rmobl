import 'dart:typed_data';

import 'resample.dart';
import 'voice_audio.dart';

/// Codes voice for the radio in one direction. Use one per press.
abstract interface class RadioCodec {
  /// Takes one 20 ms frame at 16 kHz. Returns a coded frame once there is
  /// enough audio for one.
  Uint8List? encode(Int16List frame);

  /// The 20 ms frames in one coded frame.
  List<Int16List> decode(Uint8List coded);

  /// What to play in place of one coded frame that did not arrive.
  List<Int16List> silence();

  void close();
}

/// Codec2's own coder, for frames of [samples] at 8 kHz.
abstract interface class Codec2Frames {
  int get samples;

  Uint8List encode(Int16List pcm);

  Int16List decode(Uint8List bytes);

  void close();
}

/// Codec2 frames hold 20 or 40 ms of audio at 8 kHz.
class Codec2RadioCodec implements RadioCodec {
  Codec2RadioCodec(this._codec);

  final Codec2Frames _codec;
  final _down = Downsampler();
  final _up = Upsampler();
  final _waiting = <int>[];

  @override
  Uint8List? encode(Int16List frame) {
    _waiting.addAll(_down.add(frame));
    if (_waiting.length < _codec.samples) return null;
    final coded = _codec.encode(Int16List.fromList(_waiting));
    _waiting.clear();
    return coded;
  }

  @override
  List<Int16List> decode(Uint8List coded) =>
      _split(_up.add(_codec.decode(coded)));

  @override
  List<Int16List> silence() => _split(Int16List(_codec.samples * 2));

  static List<Int16List> _split(Int16List pcm) => [
    for (var at = 0; at < pcm.length; at += voiceFrameSamples)
      Int16List.sublistView(pcm, at, at + voiceFrameSamples),
  ];

  @override
  void close() => _codec.close();
}
