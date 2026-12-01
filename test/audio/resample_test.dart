import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/audio/resample.dart';

Int16List tone(int hertz, int rate, int count, [int from = 0]) =>
    Int16List.fromList([
      for (var i = from; i < from + count; i++)
        (10000 * sin(2 * pi * hertz * i / rate)).round(),
    ]);

double level(Iterable<int> samples) =>
    sqrt(samples.fold<double>(0, (sum, s) => sum + s * s) / samples.length);

/// Several frames through [convert], without the start while the filter fills.
List<int> through(Int16List Function(Int16List) convert, int hertz, int rate) {
  final size = rate ~/ 50;
  return [
    for (var frame = 0; frame < 10; frame++)
      ...convert(tone(hertz, rate, size, frame * size)),
  ].sublist(200);
}

void main() {
  test('halves and doubles the number of samples', () {
    expect(Downsampler().add(Int16List(320)), hasLength(160));
    expect(Upsampler().add(Int16List(160)), hasLength(320));
  });

  test('keeps a voice tone on the way down and up', () {
    final original = level(tone(1000, 16000, 320));

    final down = through(Downsampler().add, 1000, 16000);
    final up = through(Upsampler().add, 1000, 8000);

    expect(level(down), closeTo(original, original * 0.1));
    expect(level(up), closeTo(original, original * 0.1));
  });

  test('removes what 8 kHz cannot carry', () {
    // Left in, 6 kHz would be heard as a 2 kHz tone.
    final down = through(Downsampler().add, 6000, 16000);

    expect(level(down), lessThan(level(tone(6000, 16000, 320)) * 0.05));
  });

  test('joins frames without a step', () {
    final whole = Downsampler().add(tone(500, 16000, 640));
    final split = Downsampler();

    expect([
      ...split.add(tone(500, 16000, 320)),
      ...split.add(tone(500, 16000, 320, 320)),
    ], whole);
  });

  test('stays within 16 bits', () {
    final loud = Int16List.fromList([
      for (var i = 0; i < 320; i++) i % 40 < 20 ? 32767 : -32768,
    ]);

    for (final sample in Downsampler().add(loud)) {
      expect(sample, inInclusiveRange(-32768, 32767));
    }
  });
}
