import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/radio/radio_settings.dart';
import 'package:rmobl/radio/radio_voice.dart';

RadioSettings at(int spreadingFactor, int bandwidth) => RadioSettings(
  frequency: 915000000,
  bandwidth: bandwidth,
  spreadingFactor: spreadingFactor,
  codingRate: 5,
  txPower: 1,
);

void main() {
  test('times a packet as the firmware does', () {
    // 320 bytes of audio make a 403 byte packet: a 4 byte voice header, padded
    // to 336, with 19 + 16 + 32 around it. It goes as frames of 255 and 150
    // bytes. At SF8 and 500 kHz a symbol is 0.512 ms and the preamble is 47
    // symbols, so they take 384.25 and 249.25 symbols. Before them the radio
    // waits 48 ms and, on average, 7 slots of 24 ms.
    const expected = (384.25 + 249.25) * 0.512 + 48 + 7 * 24;

    final time = radioPacketTime(at(8, 500000), 320);

    expect(time.inMicroseconds / 1000, closeTo(expected, 0.1));
  });

  test('chooses Opus where it fits', () {
    final plan = chooseVoice(at(6, 500000))!;

    expect(plan.voice, anyOf(RadioVoice.opus8, RadioVoice.opus6));
  });

  for (final (spreadingFactor, bandwidth, voice, shortest, longest) in [
    (8, 500000, RadioVoice.codec3200, 700, 900),
    (7, 125000, RadioVoice.codec1600, 900, 1300),
    (8, 125000, RadioVoice.codec700, 1000, 1500),
  ]) {
    test('chooses ${voice.name} at SF$spreadingFactor and $bandwidth Hz', () {
      final plan = chooseVoice(at(spreadingFactor, bandwidth))!;

      expect(plan.voice, voice);
      expect(
        bundleLength(plan).inMilliseconds,
        inInclusiveRange(shortest, longest),
      );
    });
  }

  test('has no voice where nothing fits', () {
    expect(chooseVoice(at(9, 125000)), isNull);
    expect(chooseVoice(at(12, 125000)), isNull);
  });

  test('keeps every plan within the packet, the delay and the channel', () {
    var plans = 0;
    for (var spreadingFactor = 5; spreadingFactor <= 12; spreadingFactor++) {
      for (final bandwidth in [62500, 125000, 250000, 500000, 812500]) {
        final settings = at(spreadingFactor, bandwidth);
        final plan = chooseVoice(settings);
        if (plan == null) continue;
        plans++;
        final length = bundleLength(plan);
        final bytes = plan.frames * plan.voice.frameBytes;
        expect(bytes, lessThanOrEqualTo(396));
        expect(length.inMilliseconds, inInclusiveRange(240, 1500));
        expect(
          radioPacketTime(settings, bytes).inMicroseconds,
          lessThanOrEqualTo(length.inMicroseconds * 7 ~/ 10),
        );
      }
    }
    expect(plans, greaterThan(10));
  });

  test('knows a mode by the number it is sent as', () {
    for (final voice in RadioVoice.values) {
      expect(RadioVoice.of(voice.id), voice);
    }
    expect(RadioVoice.of(0), isNull);
    expect(RadioVoice.of(200), isNull);
  });
}
