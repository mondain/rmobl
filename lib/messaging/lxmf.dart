import 'dart:convert';
import 'dart:typed_data';

// The LXMF message format, from its published description and from what a
// stock client sends; its source was not used. A message is the destination,
// the source, the source's signature and a MessagePack payload of time, title,
// content and fields. The signature covers destination, source, payload and
// the digest of those three, which is the message's id.

const _address = 16;
const _signatureSize = 64;
const _headerSize = 2 * _address + _signatureSize;

/// SHA-256 of some bytes.
typedef Digest = Uint8List Function(Uint8List data);

class LxmfMessage {
  LxmfMessage({
    required this.destination,
    required this.source,
    required this.time,
    this.title = '',
    this.content = '',
  });

  final Uint8List destination;
  final Uint8List source;
  final DateTime time;
  final String title;
  final String content;

  Uint8List encode({
    required Uint8List Function(Uint8List data) sign,
    required Digest sha256,
  }) {
    final payload = BytesBuilder()
      ..addByte(0x94) // Four items.
      ..addByte(0xcb)
      ..add(
        (ByteData(8)..setFloat64(0, time.microsecondsSinceEpoch / 1e6)).buffer
            .asUint8List(),
      );
    _writeBytes(payload, utf8.encode(title));
    _writeBytes(payload, utf8.encode(content));
    payload.addByte(0x80); // No fields.
    final body = payload.takeBytes();
    final hashed = Uint8List.fromList([...destination, ...source, ...body]);
    final signature = sign(Uint8List.fromList([...hashed, ...sha256(hashed)]));
    return Uint8List.fromList([
      ...destination,
      ...source,
      ...signature,
      ...body,
    ]);
  }

  static void _writeBytes(BytesBuilder out, List<int> bytes) {
    final length = bytes.length;
    if (length < 0x100) {
      out.add([0xc4, length]);
    } else if (length < 0x10000) {
      out.add([0xc5, length >> 8, length & 0xff]);
    } else {
      out.add([
        0xc6,
        length >> 24,
        (length >> 16) & 0xff,
        (length >> 8) & 0xff,
        length & 0xff,
      ]);
    }
    out.add(bytes);
  }
}

/// A received message, and what is needed to check who sent it.
class ReceivedLxmf {
  ReceivedLxmf._(this.message, this.id, this.signature, this.signed);

  final LxmfMessage message;
  final Uint8List id;
  final Uint8List signature;
  final Uint8List signed;

  /// Reads a whole message. Throws [FormatException] if it is not one.
  static ReceivedLxmf decode(Uint8List bytes, {required Digest sha256}) {
    if (bytes.length <= _headerSize) {
      throw const FormatException('Too short for a message');
    }
    final destination = bytes.sublist(0, _address);
    final source = bytes.sublist(_address, 2 * _address);
    final body = bytes.sublist(_headerSize);
    final reader = _Reader(body);
    final items = reader.arrayLength();
    if (items < 4) throw const FormatException('Not a message payload');
    final seconds = reader.number();
    // Beyond what a DateTime holds, or not a number at all.
    if (!(seconds >= 0 && seconds < 1e11)) {
      throw const FormatException('Not a time');
    }
    final title = reader.text();
    final content = reader.text();
    for (var i = 3; i < items; i++) {
      reader.skip();
    }
    if (!reader.done) throw const FormatException('Bytes after the message');
    final hashed = Uint8List.fromList([...destination, ...source, ...body]);
    final id = sha256(hashed);
    return ReceivedLxmf._(
      LxmfMessage(
        destination: destination,
        source: source,
        time: DateTime.fromMicrosecondsSinceEpoch(
          (seconds * 1e6).round(),
          isUtc: true,
        ),
        title: title,
        content: content,
      ),
      id,
      bytes.sublist(2 * _address, _headerSize),
      Uint8List.fromList([...hashed, ...id]),
    );
  }
}

/// Reads as much MessagePack as a payload needs, from bytes a stranger chose.
class _Reader {
  _Reader(this._bytes);

  static const _maxDepth = 16;

  final Uint8List _bytes;
  int _at = 0;

  bool get done => _at == _bytes.length;

  Uint8List _take(int count) {
    if (count > _bytes.length - _at) {
      throw const FormatException('The message ends early');
    }
    final taken = Uint8List.sublistView(_bytes, _at, _at + count);
    _at += count;
    return taken;
  }

  int _byte() => _take(1)[0];

  int _length(int width) =>
      _take(width).fold(0, (value, byte) => value * 256 + byte);

  ByteData _data(int width) => ByteData.sublistView(_take(width));

  int arrayLength() {
    final type = _byte();
    if (type >= 0x90 && type <= 0x9f) return type & 0x0f;
    if (type == 0xdc) return _length(2);
    if (type == 0xdd) return _length(4);
    throw const FormatException('Not a list');
  }

  double number() => switch (_byte()) {
    0xcb => _data(8).getFloat64(0),
    0xca => _data(4).getFloat32(0),
    0xce => _length(4).toDouble(),
    _ => throw const FormatException('Not a number'),
  };

  /// Text sent as bytes or as a string.
  String text() {
    final type = _byte();
    final length = switch (type) {
      >= 0xa0 && <= 0xbf => type & 0x1f,
      0xc4 || 0xd9 => _length(1),
      0xc5 || 0xda => _length(2),
      0xc6 || 0xdb => _length(4),
      _ => throw const FormatException('Not text'),
    };
    return utf8.decode(_take(length), allowMalformed: true);
  }

  /// Passes over one value of any kind.
  void skip([int depth = 0]) {
    if (depth > _maxDepth) throw const FormatException('Nested too deeply');
    final type = _byte();
    var values = 0;
    switch (type) {
      case <= 0x7f || >= 0xe0 || 0xc0 || 0xc2 || 0xc3:
        break;
      case >= 0x80 && <= 0x8f:
        values = 2 * (type & 0x0f);
      case >= 0x90 && <= 0x9f:
        values = type & 0x0f;
      case >= 0xa0 && <= 0xbf:
        _take(type & 0x1f);
      case 0xc4 || 0xd9:
        _take(_length(1));
      case 0xc5 || 0xda:
        _take(_length(2));
      case 0xc6 || 0xdb:
        _take(_length(4));
      // Extensions have a type byte before their data.
      case 0xc7:
        _take(_length(1) + 1);
      case 0xc8:
        _take(_length(2) + 1);
      case 0xc9:
        _take(_length(4) + 1);
      case 0xcc || 0xd0:
        _take(1);
      case 0xcd || 0xd1:
        _take(2);
      case 0xca || 0xce || 0xd2:
        _take(4);
      case 0xcb || 0xcf || 0xd3:
        _take(8);
      case >= 0xd4 && <= 0xd8:
        _take(1 + (1 << (type - 0xd4)));
      case 0xdc:
        values = _length(2);
      case 0xdd:
        values = _length(4);
      case 0xde:
        values = 2 * _length(2);
      case 0xdf:
        values = 2 * _length(4);
      default:
        throw const FormatException('Unknown value');
    }
    // Each value takes a byte at least, so a false count runs out of them.
    for (var i = 0; i < values; i++) {
      skip(depth + 1);
    }
  }
}
