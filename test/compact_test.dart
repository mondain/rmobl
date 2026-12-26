import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/messaging/compact.dart';
import 'package:rmobl/messaging/deflate.dart';

void main() {
  CompactBody body(String text, {int number = 7}) =>
      CompactBody(number: number, text: text);

  Uint8List encode(String text, {int number = 7}) =>
      body(text, number: number).encode(deflate);

  CompactBody decode(Uint8List bytes) => CompactBody.decode(bytes, deflate);

  test('a short message costs five bytes beyond its text', () {
    final bytes = encode('qzx', number: 0x01020304);

    expect(bytes, [0x10, 1, 2, 3, 4, ...utf8.encode('qzx')]);
    expect(decode(bytes).text, 'qzx');
    expect(decode(bytes).number, 0x01020304);
  });

  test('compresses only what gets smaller', () {
    const text = 'I will be there in ten minutes, see you at home';
    final bytes = encode(text);

    expect(bytes.first, 0x11);
    expect(bytes.length, lessThan(5 + text.length * 2 ~/ 3));
    expect(decode(bytes).text, text);
  });

  test('keeps any text as it was', () {
    for (final text in ['Grüße aus München 🌧', 'on my way ' * 400, 'x']) {
      expect(decode(encode(text)).text, text);
    }
  });

  // What the dictionary makes of a phrase is part of the format: a changed
  // dictionary would garble messages from other versions.
  test('reads what was compressed by the first version', () {
    final golden = base64Decode(_golden);

    expect(decode(golden).text, 'see you tomorrow at home');
  });

  test('rejects what it cannot read', () {
    for (final bytes in [
      <int>[],
      [0x10, 0, 0, 0],
      // Another version, and a method that does not exist.
      [0x20, 0, 0, 0, 1, 65],
      [0x12, 0, 0, 0, 1, 65],
      // Not deflate, and not UTF-8.
      [0x11, 0, 0, 0, 1, 0xff, 0xff],
      [0x10, 0, 0, 0, 1, 0xff],
    ]) {
      expect(
        () => decode(Uint8List.fromList(bytes)),
        throwsFormatException,
        reason: '$bytes',
      );
    }
  });

  test('will not expand a small packet without limit', () {
    final bomb = Uint8List.fromList([
      0x11,
      0,
      0,
      0,
      1,
      ...deflate.compress(Uint8List(1 << 20)),
    ]);

    expect(bomb.length, lessThan(2000));
    expect(() => decode(bomb), throwsFormatException);
  });

  test('signs over the recipient, the sender and the body', () {
    final sender = Uint8List(16)..fillRange(0, 16, 1);
    final recipient = Uint8List(16)..fillRange(0, 16, 2);
    final content = encode('hi');
    late Uint8List covered;
    final signed = signCompact(
      recipient: recipient,
      sender: sender,
      body: content,
      sign: (data) {
        covered = data;
        return Uint8List(64)..fillRange(0, 64, 3);
      },
    );

    expect(covered, [...recipient, ...sender, ...content]);
    expect(signed, [
      ...recipient,
      ...sender,
      ...List.filled(64, 3),
      ...content,
    ]);
  });
}

const _golden = 'EQAAAAeDhTk8akFGAoMOAA==';
