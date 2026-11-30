import 'dart:convert';
import 'dart:typed_data';

import 'ptt_identity.dart';

// A private identity as text. Base32 is what Sideband and `rnid -B` exchange;
// hex and URL-safe Base64 are rnid's other forms.

const _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

/// Padded Base32, RFC 4648.
String encodeIdentity(Uint8List identity) {
  final text = StringBuffer();
  var bits = 0;
  var count = 0;
  for (final byte in identity) {
    bits = ((bits << 8) | byte) & 0xfff;
    count += 8;
    while (count >= 5) {
      count -= 5;
      text.write(_alphabet[(bits >> count) & 31]);
    }
  }
  if (count > 0) text.write(_alphabet[(bits << (5 - count)) & 31]);
  while (text.length % 8 != 0) {
    text.write('=');
  }
  return text.toString();
}

/// Null unless [text] holds exactly one private identity.
Uint8List? decodeIdentity(String text) {
  final compact = text.replaceAll(RegExp(r'\s'), '');
  // The three forms have different lengths for 64 bytes.
  if (RegExp(r'^[0-9a-fA-F]{128}$').hasMatch(compact)) {
    return Uint8List.fromList([
      for (var i = 0; i < compact.length; i += 2)
        int.parse(compact.substring(i, i + 2), radix: 16),
    ]);
  }
  if (RegExp(r'^[A-Za-z0-9_-]{86}(==)?$').hasMatch(compact)) {
    return base64Url.decode(base64Url.normalize(compact));
  }
  return _decodeBase32(compact);
}

Uint8List? _decodeBase32(String text) {
  // 64 bytes are 103 characters, plus one of padding.
  final match = RegExp(r'^([A-Z2-7]{103})=?$').firstMatch(text.toUpperCase());
  if (match == null) return null;
  final bytes = Uint8List(identitySize);
  var bits = 0;
  var count = 0;
  var index = 0;
  for (final character in match[1]!.split('')) {
    bits = ((bits << 5) | _alphabet.indexOf(character)) & 0xfff;
    count += 5;
    if (count >= 8) {
      count -= 8;
      bytes[index++] = (bits >> count) & 255;
    }
  }
  return bytes;
}
