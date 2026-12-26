import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'compact.dart';

/// Deflate with a dictionary, without which short messages hardly shrink. The
/// dictionary is part of `rmobl.pm`: changing it takes a new method number.
/// The most common pieces are last, where they cost least to refer to.
final _dictionary = ascii.encode(
  'Good morning Good night Happy weather because minutes tomorrow '
  'tonight today later soon around before after please sorry thank you '
  'thanks no problem see you on the way running late call me text me '
  'message radio signal battery home work meet at the what time when '
  "where how are you can you could you do you have did you get I don't "
  "know I think I will I'll be there in I'm at we're going to that's "
  "it's let's not now here there and the for you with this that have "
  'just back get got will can but was is are to of in on a I ',
);

// Dart's zlib only takes a dictionary with the zlib wrapper, which would add
// ten bytes to every message. So the wrapper is cut off here, and to read, the
// dictionary goes ahead of the data as an uncompressed block of its own.
const _zlibHeader = 6;
const _zlibTrailer = 4;

final _primer = Uint8List.fromList([
  0,
  _dictionary.length & 0xff,
  _dictionary.length >> 8,
  ~_dictionary.length & 0xff,
  (~_dictionary.length >> 8) & 0xff,
  ..._dictionary,
]);

final Compression deflate = (
  compress: (data) {
    final wrapped = ZLibCodec(level: 9, dictionary: _dictionary).encode(data);
    return Uint8List.fromList(
      wrapped.sublist(_zlibHeader, wrapped.length - _zlibTrailer),
    );
  },
  decompress: (data, limit) {
    final filter = RawZLibFilter.inflateFilter(raw: true);
    final input = Uint8List.fromList([..._primer, ...data]);
    filter.process(input, 0, input.length);
    // Taken a piece at a time, to stop before a small input fills the memory.
    final out = BytesBuilder();
    for (
      var piece = filter.processed();
      piece != null;
      piece = filter.processed()
    ) {
      out.add(piece);
      if (out.length > _dictionary.length + limit) {
        throw const FormatException('Message too long');
      }
    }
    return Uint8List.sublistView(out.takeBytes(), _dictionary.length);
  },
);
