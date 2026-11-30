import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rmobl/native/opus.dart';
import 'package:rmobl/native/reticulum_node.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Int16List tone(int frame) => Int16List.fromList([
    for (var i = 0; i < opusFrameSamples; i++)
      (8000 * sin(2 * pi * 440 * (frame * opusFrameSamples + i) / 16000))
          .round(),
  ]);

  double energy(Int16List pcm) =>
      pcm.fold(0.0, (sum, sample) => sum + sample * sample) / pcm.length;

  for (final profile in OpusProfile.values) {
    test('Opus ${profile.name} keeps a tone and conceals loss', () {
      final encoder = OpusEncoder(profile);
      final decoder = OpusDecoder();
      addTearDown(encoder.close);
      addTearDown(decoder.close);

      var decoded = Int16List(0);
      for (var frame = 0; frame < 10; frame++) {
        final packet = encoder.encode(tone(frame));
        expect(packet.length, inInclusiveRange(1, 255));
        decoded = decoder.decode(packet);
        expect(decoded, hasLength(opusFrameSamples));
      }
      // The source sine has a mean square of 3.2e7.
      expect(energy(decoded), inInclusiveRange(1.6e7, 6.4e7));
      expect(decoder.decode(null), hasLength(opusFrameSamples));
    });
  }

  test('Opus rejects bad input and use after close', () {
    final encoder = OpusEncoder();
    final decoder = OpusDecoder();
    expect(() => encoder.encode(Int16List(10)), throwsArgumentError);
    expect(() => decoder.decode(Uint8List(0)), throwsArgumentError);
    encoder.close();
    encoder.close();
    decoder.close();
    expect(() => encoder.encode(Int16List(opusFrameSamples)), throwsStateError);
    expect(() => decoder.decode(null), throwsStateError);
  });

  test('the node creates and verifies announces', () {
    final node = ReticulumNode.instance;
    node.start();
    final own = node.destination;
    expect(own, hasLength(destinationSize));

    final packet = node.announce(DateTime.now());
    expect(node.readAnnounce(packet), own);

    packet[packet.length - 1] ^= 1;
    expect(node.readAnnounce(packet), isNull);
    expect(node.readAnnounce(Uint8List(3)), isNull);
    expect(node.readAnnounce(Uint8List(0)), isNull);

    node.start();
    expect(node.destination, isNot(own));
  });
}
