import 'dart:convert';
import 'dart:typed_data';

import 'identity_text.dart';
import 'ptt_identity.dart';

/// The platform side of importing an identity from a file.
abstract interface class IdentityFiles {
  /// Lets the user choose a file. Null if they do not.
  Future<Uint8List?> pick();

  Stream<List<int>> gunzip(Stream<List<int>> compressed);
}

const _chunk = 64 * 1024;
const _block = 512;
// A key as text is far shorter than this.
const _textLimit = 4096;

/// The private identity in a file, or null if it holds none. Reads a Sideband
/// backup (a gzipped tar with `primary_identity` in its top folder), a
/// Reticulum identity file (the bare bytes), or a key as text.
Future<Uint8List?> identityFromFile(
  Uint8List file,
  Stream<List<int>> Function(Stream<List<int>>) gunzip,
) async {
  if (file.length == identitySize) return file;
  if (file.length > 2 && file[0] == 0x1f && file[1] == 0x8b) {
    // In pieces, so that a large backup is not unpacked into memory at once.
    final pieces = Stream.fromIterable([
      for (var at = 0; at < file.length; at += _chunk)
        Uint8List.sublistView(
          file,
          at,
          at + _chunk < file.length ? at + _chunk : file.length,
        ),
    ]);
    try {
      return await _fromTar(gunzip(pieces));
    } on FormatException {
      return null;
    }
  }
  if (file.length > _textLimit) return null;
  return decodeIdentity(latin1.decode(file));
}

/// Reads entries until the primary identity, keeping only headers and it.
Future<Uint8List?> _fromTar(Stream<List<int>> tar) async {
  final buffer = <int>[];
  var skip = 0;
  var wanted = false;
  await for (var data in tar) {
    if (skip > 0) {
      final skipped = skip < data.length ? skip : data.length;
      skip -= skipped;
      data = data.sublist(skipped);
    }
    buffer.addAll(data);
    var at = 0;
    while (true) {
      if (wanted) {
        if (buffer.length - at < identitySize) break;
        return Uint8List.fromList(buffer.sublist(at, at + identitySize));
      }
      if (buffer.length - at < _block) break;
      final header = buffer.sublist(at, at + _block);
      at += _block;
      // The archive ends with zeroed blocks.
      if (header[0] == 0) return null;
      final size = int.tryParse(_field(header, 124, 12).trim(), radix: 8);
      if (size == null || size < 0) return null;
      final type = header[156];
      final name = _field(header, 0, 100).split('/');
      wanted =
          (type == 0 || type == 0x30) &&
          size == identitySize &&
          name.length <= 2 &&
          name.last == 'primary_identity';
      if (wanted) continue;
      // Data is padded to whole blocks.
      final length = (size + _block - 1) ~/ _block * _block;
      final available = buffer.length - at;
      if (length <= available) {
        at += length;
      } else {
        skip = length - available;
        at = buffer.length;
      }
    }
    buffer.removeRange(0, at);
  }
  return null;
}

String _field(List<int> header, int start, int length) {
  final bytes = header.sublist(start, start + length);
  final end = bytes.indexOf(0);
  return latin1.decode(end < 0 ? bytes : bytes.sublist(0, end));
}
