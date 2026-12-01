import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/audio/radio_codec.dart';

class FakeFrames implements Codec2Frames {
  FakeFrames(this.samples);

  @override
  final int samples;
  final encoded = <int>[];
  bool closed = false;

  @override
  Uint8List encode(Int16List pcm) {
    encoded.add(pcm.length);
    return Uint8List.fromList([encoded.length]);
  }

  @override
  Int16List decode(Uint8List bytes) => Int16List(samples);

  @override
  void close() => closed = true;
}

void main() {
  test('codes a 20 ms Codec2 frame from each frame of audio', () {
    final frames = FakeFrames(160);
    final codec = Codec2RadioCodec(frames);

    expect(codec.encode(Int16List(320)), [1]);
    expect(frames.encoded, [160]);
    expect(codec.decode(Uint8List(8)).map((f) => f.length), [320]);
    expect(codec.silence().map((f) => f.length), [320]);
  });

  test('gathers two frames of audio for a 40 ms Codec2 frame', () {
    final frames = FakeFrames(320);
    final codec = Codec2RadioCodec(frames);

    expect(codec.encode(Int16List(320)), isNull);
    expect(codec.encode(Int16List(320)), [1]);
    expect(codec.encode(Int16List(320)), isNull);

    expect(frames.encoded, [320]);
    expect(codec.decode(Uint8List(6)).map((f) => f.length), [320, 320]);
    expect(codec.silence().map((f) => f.length), [320, 320]);
    expect(codec.silence().expand((f) => f), everyElement(0));
  });

  test('closes its coder', () {
    final frames = FakeFrames(160);

    Codec2RadioCodec(frames).close();

    expect(frames.closed, isTrue);
  });
}
