import 'dart:convert';
import 'dart:typed_data';

/// How `rmobl.pm` shrinks text. [decompress] throws a [FormatException] rather
/// than make more than limit bytes.
typedef Compression = ({
  Uint8List Function(Uint8List data) compress,
  Uint8List Function(Uint8List data, int limit) decompress,
});

/// The most bytes of text in a body.
const compactTextLimit = 16384;

// The first byte of a body: the version, then how the text is held.
const _plain = 0x10;
const _deflated = 0x11;
const _header = 5;

/// The body of an `rmobl.pm` message: a byte saying how to read it, four that
/// tell it from another with the same text, and the text in UTF-8, compressed
/// when that makes it smaller.
///
/// Over a link whose initiator has identified itself this is the whole message.
/// A single packet also has to say who sent it: see [signCompact].
class CompactBody {
  const CompactBody({required this.number, required this.text});

  final int number;
  final String text;

  Uint8List encode(Compression compression) {
    var content = utf8.encode(text);
    var method = _plain;
    final smaller = compression.compress(content);
    if (smaller.length < content.length) {
      content = smaller;
      method = _deflated;
    }
    return (BytesBuilder(copy: false)
          ..addByte(method)
          ..add(Uint8List(4)..buffer.asByteData().setUint32(0, number))
          ..add(content))
        .takeBytes();
  }

  static CompactBody decode(Uint8List bytes, Compression compression) {
    if (bytes.length < _header ||
        (bytes[0] != _plain && bytes[0] != _deflated)) {
      throw const FormatException('Not an rmobl.pm message');
    }
    var content = Uint8List.sublistView(bytes, _header);
    if (bytes[0] == _deflated) {
      content = compression.decompress(content, compactTextLimit);
    }
    return CompactBody(
      number: ByteData.sublistView(bytes, 1, _header).getUint32(0),
      text: utf8.decode(content),
    );
  }
}

/// A message as one packet carries it, after the recipient that the packet is
/// addressed to: the sender's messaging address, their signature and [body].
Uint8List signCompact({
  required Uint8List recipient,
  required Uint8List sender,
  required Uint8List body,
  required Uint8List Function(Uint8List) sign,
}) {
  final signature = sign(compactSigned(recipient, sender, body));
  return Uint8List.fromList([...recipient, ...sender, ...signature, ...body]);
}

/// What the signature of a message in one packet covers.
Uint8List compactSigned(
  Uint8List recipient,
  Uint8List sender,
  Uint8List body,
) => Uint8List.fromList([...recipient, ...sender, ...body]);
