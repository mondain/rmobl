import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/ptt/identity_text.dart';

// Stock Reticulum's encodings of the bytes 0 to 63.
const base32 =
    'AAAQEAYEAUDAOCAJBIFQYDIOB4IBCEQTCQKRMFYYDENBWHA5DYPSAIJCEMSCKJRH'
    'FAUSUKZMFUXC6MBRGIZTINJWG44DSOR3HQ6T4PY=';
const base64Url =
    'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8gISIjJCUmJygpKissLS4v'
    'MDEyMzQ1Njc4OTo7PD0-Pw==';

void main() {
  final identity = Uint8List.fromList(List.generate(64, (i) => i));

  test('writes the Base32 text that Reticulum does', () {
    expect(encodeIdentity(identity), base32);
  });

  test('reads Base32, however it was pasted', () {
    final wrapped = ' ${base32.substring(0, 40)}\n${base32.substring(40)} ';

    expect(decodeIdentity(base32), identity);
    expect(decodeIdentity(wrapped.toLowerCase()), identity);
    expect(decodeIdentity(base32.replaceAll('=', '')), identity);
  });

  test('reads the hex and Base64 forms that rnid writes', () {
    final hex = [
      for (final byte in identity) byte.toRadixString(16).padLeft(2, '0'),
    ].join();

    expect(decodeIdentity(hex), identity);
    expect(decodeIdentity(base64Url), identity);
  });

  test('refuses anything that is not exactly one identity', () {
    for (final text in [
      '',
      'hello',
      base32.substring(0, 96),
      '${base32.replaceAll('=', '')}AAAAAAAA',
      '1${base32.substring(1)}',
      '00' * 63,
      '00' * 65,
    ]) {
      expect(decodeIdentity(text), isNull, reason: text);
    }
  });
}
