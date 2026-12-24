import 'dart:typed_data';

/// Puts call audio that arrives unevenly back into a steady run of frames.
class JitterBuffer {
  JitterBuffer({this.delay = 3, this.limit = 10});

  /// Frames held before playing starts.
  final int delay;

  /// The most that wait, and the most concealed in a row.
  final int limit;

  final _waiting = <int, Uint8List>{};
  // The sequence to play next; null while filling up.
  int? _next;
  int _concealed = 0;

  // Sequences wrap at 65536.
  static bool _isAhead(int a, int b) {
    final distance = (a - b) & 0xffff;
    return distance > 0 && distance < 0x8000;
  }

  int get _oldest => _waiting.keys.reduce((a, b) => _isAhead(a, b) ? b : a);

  void add(int sequence, Uint8List packet) {
    final next = _next;
    if (next != null && _isAhead(next, sequence)) return;
    _waiting[sequence] = packet;
    if (_waiting.length > limit) {
      _waiting.remove(_oldest);
      if (next != null) _next = _oldest;
    }
  }

  /// Called once a frame. Null: play nothing yet. A null packet: conceal one.
  ({Uint8List? packet})? next() {
    var next = _next;
    if (next == null) {
      if (_waiting.length < delay) return null;
      next = _oldest;
      _concealed = 0;
    }
    final packet = _waiting.remove(next);
    if (packet != null) {
      _concealed = 0;
    } else if (_waiting.isEmpty && _concealed >= limit) {
      _next = null;
      return null;
    } else {
      _concealed++;
    }
    _next = (next + 1) & 0xffff;
    return (packet: packet);
  }
}
