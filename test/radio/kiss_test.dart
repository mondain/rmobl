import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/radio/kiss.dart';

void main() {
  test('escapes the delimiter and escape bytes', () {
    expect(kissEncode(0x00, [0xc0, 0xdb, 0x01]), [
      0xc0, 0x00, 0xdb, 0xdc, 0xdb, 0xdd, 0x01, 0xc0, //
    ]);
  });

  test('decodes frames split across reads and ignores leading noise', () {
    final decoder = KissDecoder();
    final bytes = [
      0x55,
      0xaa,
      ...kissEncode(0x00, [0xc0, 0xdb, 7]),
    ];
    final frames = [
      for (final byte in bytes) ...decoder.add([byte]),
    ];

    expect(frames.single.command, 0x00);
    expect(frames.single.data, [0xc0, 0xdb, 7]);
  });

  test('drops frames with a bad escape or too much data, then recovers', () {
    final decoder = KissDecoder();
    final frames = decoder.add([
      0xc0, 0x00, 0xdb, 0x01, 0xc0, //
      0x00, ...List.filled(2000, 1), 0xc0,
      ...kissEncode(0x08, [0x46]),
    ]);

    expect(frames.single.command, 0x08);
  });
}
