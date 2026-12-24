import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/call/jitter_buffer.dart';

void main() {
  late JitterBuffer buffer;
  setUp(() => buffer = JitterBuffer());

  /// Adds frames whose one byte is their sequence's low byte.
  void add(List<int> sequences) {
    for (final s in sequences) {
      buffer.add(s, Uint8List.fromList([s & 0xff]));
    }
  }

  /// What the next [count] ticks play: a byte, 'gap', or 'wait'.
  List<Object> play(int count) => [
    for (var i = 0; i < count; i++)
      switch (buffer.next()) {
        null => 'wait',
        (packet: final packet) => packet?.first ?? 'gap',
      },
  ];

  test('holds three frames before playing', () {
    add([0, 1]);
    expect(play(1), ['wait']);
    add([2]);
    expect(play(3), [0, 1, 2]);
  });

  test('puts late arrivals in order', () {
    add([2, 0, 1]);
    expect(play(3), [0, 1, 2]);
  });

  test('conceals a missing frame', () {
    add([0, 1, 3]);
    expect(play(4), [0, 1, 'gap', 3]);
  });

  test('drops one older than already played', () {
    add([5, 6, 7]);
    expect(play(2), [5, 6]);
    add([4]);
    expect(play(1), [7]);
    expect(play(1), ['gap']);
  });

  test('drops duplicates', () {
    add([0, 0, 0]);
    expect(play(1), ['wait']);
  });

  test('never holds more than ten, losing the oldest', () {
    add([for (var i = 0; i < 14; i++) i]);
    expect(play(10), [4, 5, 6, 7, 8, 9, 10, 11, 12, 13]);
  });

  test('carries on across 65535 to 0', () {
    add([65534, 65535, 0, 1]);
    expect(play(4), [254, 255, 0, 1]);
  });

  test('stops concealing when nothing arrives, then starts again', () {
    add([0, 1, 2]);
    play(3);
    expect(play(11), [...List.filled(10, 'gap'), 'wait']);
    // As after a mute: the numbers carry on where they stopped.
    add([3, 4]);
    expect(play(1), ['wait']);
    add([5]);
    expect(play(3), [3, 4, 5]);
  });
}
