import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/call/call_signaling.dart';

void main() {
  const signaling = RmoblCallSignaling();
  final messages = <CallMessage, List<int>>{
    const CallOffer(): [6],
    const CallAnswer(): [7],
    const CallDecline(): [8],
    CallAudioFrame(0x0102, Uint8List.fromList([9, 8])): [9, 1, 2, 9, 8],
    const CallRinging(): [10],
    const CallStillThere(): [11],
  };

  test('uses the bytes of the design', () {
    messages.forEach((message, bytes) {
      expect(signaling.encode(message), bytes);
    });
  });

  test('round trips every message', () {
    for (final bytes in messages.values) {
      final decoded = signaling.decode(Uint8List.fromList(bytes));
      expect(signaling.encode(decoded!), bytes);
    }
  });

  test('ignores what is not a call message', () {
    for (final bytes in <List<int>>[
      [],
      [1, 5],
      [3],
      [99],
      [9],
      [9, 0],
      [9, 0, 1],
    ]) {
      expect(signaling.decode(Uint8List.fromList(bytes)), isNull);
    }
  });
}
