import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/messaging/lxmf.dart';

final _destination = Uint8List.fromList(List.filled(16, 0xd1));
final _source = Uint8List.fromList(List.filled(16, 0x5c));
final _signature = Uint8List.fromList(List.filled(64, 0x51));

// Stands in for SHA-256, keeping what it was given visible.
Uint8List _digest(Uint8List data) => Uint8List(32)..[0] = data.length & 0xff;

// 1798241012.5 seconds, as a big endian double.
final _time = (ByteData(8)..setFloat64(0, 1798241012.5)).buffer.asUint8List();

// [time, title, content, fields], as observed from Sideband.
List<int> _payload(String title, String content, [List<int>? fields]) => [
  0x94,
  0xcb,
  ..._time,
  0xc4,
  utf8.encode(title).length,
  ...utf8.encode(title),
  0xc4,
  utf8.encode(content).length,
  ...utf8.encode(content),
  ...fields ?? [0x80],
];

Uint8List _wire(List<int> payload) => Uint8List.fromList([
  ..._destination,
  ..._source,
  ..._signature,
  ...payload,
]);

LxmfMessage _message({String title = '', String content = 'hello'}) =>
    LxmfMessage(
      destination: _destination,
      source: _source,
      time: DateTime.fromMillisecondsSinceEpoch(1798241012500, isUtc: true),
      title: title,
      content: content,
    );

ReceivedLxmf _decode(Uint8List bytes) =>
    ReceivedLxmf.decode(bytes, sha256: _digest);

void main() {
  test('writes the addresses, signature and payload', () {
    Uint8List? signed;
    final bytes = _message(title: 'Hi').encode(
      sign: (data) {
        signed = data;
        return _signature;
      },
      sha256: _digest,
    );

    expect(bytes, _wire(_payload('Hi', 'hello')));
    // The signature covers the addresses, the payload and then their digest.
    final hashed = [..._destination, ..._source, ..._payload('Hi', 'hello')];
    expect(signed, [...hashed, ..._digest(Uint8List.fromList(hashed))]);
  });

  test('writes long text with a longer length', () {
    final bytes = _message(content: 'a' * 70000)
        .encode(sign: (_) => _signature, sha256: _digest);

    expect(_decode(bytes).message.content, hasLength(70000));
    final short = _message(content: 'b' * 300)
        .encode(sign: (_) => _signature, sha256: _digest);
    expect(_decode(short).message.content, 'b' * 300);
  });

  test('reads a message and what its signature covers', () {
    final received = _decode(_wire(_payload('Hi', 'héllo')));

    expect(received.message.destination, _destination);
    expect(received.message.source, _source);
    expect(received.message.title, 'Hi');
    expect(received.message.content, 'héllo');
    expect(received.signature, _signature);
    expect(
      received.message.time,
      DateTime.fromMillisecondsSinceEpoch(1798241012500, isUtc: true),
    );
    final hashed = [..._destination, ..._source, ..._payload('Hi', 'héllo')];
    expect(received.id, _digest(Uint8List.fromList(hashed)));
    expect(received.signed, [...hashed, ...received.id]);
  });

  test('passes over fields it does not use', () {
    // An icon and telemetry, as Sideband sends them, and every other kind of
    // value a field could hold.
    final fields = [
      0x83,
      0x04,
      0x93,
      0xa7,
      ...utf8.encode('account'),
      0xc4,
      3,
      0,
      0,
      0,
      0xc4,
      3,
      1,
      1,
      1,
      0x02,
      0xc5,
      0x01,
      0x00,
      ...List.filled(256, 7),
      0x0c,
      0x9c,
      0xc0,
      0xc2,
      0xc3,
      0xcc,
      9,
      0xcd,
      0,
      9,
      0xce,
      0,
      0,
      0,
      9,
      0xd0,
      0xff,
      0xca,
      0,
      0,
      0,
      0,
      0xff,
      0xd9,
      1,
      0x61,
      0xd6,
      1,
      0,
      0,
      0,
      0,
      0xdc,
      0,
      1,
      0x80,
    ];

    final received = _decode(_wire(_payload('', 'hello', fields)));

    expect(received.message.content, 'hello');
  });

  test('refuses what is not a message', () {
    final good = _wire(_payload('', 'hello'));
    for (var length = 0; length < good.length; length++) {
      expect(
        () => _decode(Uint8List.sublistView(good, 0, length)),
        throwsFormatException,
        reason: 'cut at $length',
      );
    }
    for (final payload in [
      [0x80],
      [0x93, 0xcb, ..._time, 0xc4, 0, 0xc4, 0],
      [0x94, 0xc0, 0xc4, 0, 0xc4, 0, 0x80],
      [0x94, 0xcb, ..._time, 0x01, 0xc4, 0, 0x80],
      // A length far past the end.
      _payload('', '', [0xdd, 0xff, 0xff, 0xff, 0xff]),
      // Nesting far deeper than any message has.
      _payload('', '', [...List.filled(5000, 0x91), 0xc0]),
      // Bytes after the message.
      [..._payload('', 'hello'), 0x00],
      // A time no clock has.
      [
        0x94,
        0xcb,
        ...(ByteData(8)..setFloat64(0, double.nan)).buffer.asUint8List(),
        0xc4,
        0,
        0xc4,
        0,
        0x80,
      ],
    ]) {
      expect(() => _decode(_wire(payload)), throwsFormatException);
    }
  });
}
