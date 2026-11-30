import 'dart:typed_data';

// KISS framing as RNodes use it: a command byte followed by escaped data.
const _end = 0xc0;
const _escape = 0xdb;
const _escapedEnd = 0xdc;
const _escapedEscape = 0xdd;

/// Larger than any frame an RNode sends for a 500 byte Reticulum packet.
const _maxFrame = 1024;

typedef KissFrame = ({int command, Uint8List data});

Uint8List kissEncode(int command, List<int> data) => Uint8List.fromList([
  _end,
  for (final byte in [command, ...data])
    ...switch (byte) {
      _end => const [_escape, _escapedEnd],
      _escape => const [_escape, _escapedEscape],
      _ => [byte],
    },
  _end,
]);

class KissDecoder {
  final _frame = <int>[];
  bool _started = false;
  bool _escaped = false;
  bool _discard = false;

  List<KissFrame> add(List<int> bytes) {
    final frames = <KissFrame>[];
    for (var byte in bytes) {
      if (byte == _end) {
        if (_started && !_discard && !_escaped && _frame.isNotEmpty) {
          frames.add((
            command: _frame.first,
            data: Uint8List.fromList(_frame.sublist(1)),
          ));
        }
        _frame.clear();
        _started = true;
        _escaped = _discard = false;
        continue;
      }
      if (!_started || _discard) continue;
      if (_escaped) {
        _escaped = false;
        if (byte == _escapedEnd) {
          byte = _end;
        } else if (byte == _escapedEscape) {
          byte = _escape;
        } else {
          _discard = true;
          continue;
        }
      } else if (byte == _escape) {
        _escaped = true;
        continue;
      }
      if (_frame.length == _maxFrame) {
        _discard = true;
        continue;
      }
      _frame.add(byte);
    }
    return frames;
  }
}
