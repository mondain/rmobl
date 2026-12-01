import 'dart:async';
import 'dart:typed_data';

import 'package:rmobl/radio/byte_link.dart';
import 'package:rmobl/radio/kiss.dart';

/// Answers the way an RNode does over its serial port.
class FakeRNode implements ByteLink {
  FakeRNode({
    this.firmware = const [1, 80],
    this.changed = const {},
    this.answersReady = true,
  });

  /// Whether it says it is ready after each data frame.
  final bool answersReady;

  final List<int> firmware;

  /// Replies to send instead of the echo for a radio setting command.
  final Map<int, List<int>> changed;

  final _incoming = StreamController<Uint8List>();
  final _decoder = KissDecoder();
  final written = <KissFrame>[];
  bool closed = false;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> write(Uint8List bytes) async {
    for (final frame in _decoder.add(bytes)) {
      written.add(frame);
      switch (frame.command) {
        case 0x00:
          if (answersReady) reply(0x0f, [1]);
        case 0x08:
          reply(0x08, [0x46]);
        case 0x50:
          reply(0x50, firmware);
        case >= 1 && <= 6:
          reply(frame.command, changed[frame.command] ?? frame.data);
      }
    }
  }

  void reply(int command, List<int> data) =>
      _incoming.add(kissEncode(command, data));

  void unplug() => _incoming.close();

  @override
  Future<void> close() async => closed = true;
}
