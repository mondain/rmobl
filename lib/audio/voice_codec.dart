import 'dart:typed_data';

/// Compresses 20 ms frames in one direction and expands them again.
abstract interface class VoiceCodec {
  Uint8List encode(Int16List frame);

  Int16List decode(Uint8List packet);

  /// A stand-in for one frame that did not arrive.
  Int16List conceal();

  void close();
}
