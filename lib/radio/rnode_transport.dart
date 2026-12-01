import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../network/packet_transport.dart';
import 'rnode.dart';

/// Reticulum packets over an RNode, one at a time as the radio says it is ready.
class RNodeTransport implements PacketTransport {
  RNodeTransport(this._radio, {required this._bitrate}) {
    _readiness = _radio.ready.listen((_) {
      if (_awaiting == null) return;
      _stopAwaiting();
      _write();
    });
    _radio.packets.listen(
      (packet) => _packets.add(packet.data),
      // The stream ends next.
      onError: (Object _) {},
      onDone: _end,
    );
  }

  static const maxQueued = 32;

  /// The longest [close] takes before it turns the radio off regardless.
  static const _closeLimit = Duration(seconds: 10);

  /// Added to the estimated air time, for the radio to wait for a free channel.
  static const _margin = Duration(seconds: 2);

  /// How long a lost READY holds up sending: 30 s, or the air time of four full
  /// packets if that is longer.
  static Duration readyWait(int bitrate) {
    final four = Duration(milliseconds: 4 * 500 * 8000 ~/ bitrate);
    const least = Duration(seconds: 30);
    return four > least ? four : least;
  }

  final RNode _radio;
  final int _bitrate;
  final _packets = StreamController<Uint8List>();
  final _queue = Queue<Uint8List>();
  late final StreamSubscription<void> _readiness;
  // Runs while the radio has not said it is ready for the next packet.
  Timer? _awaiting;
  // The air time still to pass for what has been written, oldest first.
  final _air = Queue<Duration>();
  Timer? _transmitting;
  Completer<void>? _drained;
  bool _wrote = false;
  Future<void>? _closing;
  bool _lost = false;

  @override
  Stream<Uint8List> get packets => _packets.stream;

  @override
  int get waiting => _queue.length;

  @override
  void send(Uint8List packet) {
    if (_lost || _closing != null) throw StateError('The radio is closed');
    _queue.add(packet);
    if (_queue.length > maxQueued) _queue.removeFirst();
    _write();
  }

  void _write() {
    if (!_lost && _awaiting == null && _queue.isNotEmpty) {
      final packet = _queue.removeFirst();
      _wrote = true;
      _awaiting = Timer(readyWait(_bitrate), () {
        _awaiting = null;
        _write();
      });
      // A lost radio is reported through its packets.
      unawaited(_radio.send(packet).catchError((Object _) {}));
      _air.add(Duration(microseconds: packet.length * 8000000 ~/ _bitrate));
      _transmit();
    }
    _checkDrained();
  }

  void _transmit() {
    if (_transmitting != null || _air.isEmpty) return;
    _transmitting = Timer(_air.removeFirst(), () {
      _transmitting = null;
      _transmit();
      _checkDrained();
    });
  }

  /// Everything is written and has had its time on air.
  void _checkDrained() {
    final drained = _drained;
    if (drained == null || drained.isCompleted) return;
    if (_lost || (_queue.isEmpty && _transmitting == null)) drained.complete();
  }

  void _stopAwaiting() {
    _awaiting?.cancel();
    _awaiting = null;
  }

  void _stop() {
    _stopAwaiting();
    _transmitting?.cancel();
    _transmitting = null;
    _queue.clear();
    _air.clear();
    unawaited(_readiness.cancel());
  }

  void _end() {
    _lost = true;
    _stop();
    _checkDrained();
    // Not awaited: the future only completes once someone has listened.
    unawaited(_packets.close());
  }

  /// Sends what is queued, waits for it to be on air, then turns the radio off.
  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    // With nothing sent there is nothing to wait for.
    if (!_lost && (_wrote || _queue.isNotEmpty)) {
      final drained = _drained = Completer<void>();
      final finished = Completer<void>();
      Timer? margin;
      final limit = Timer(_closeLimit, () {
        if (!finished.isCompleted) finished.complete();
      });
      unawaited(
        drained.future.then((_) {
          if (finished.isCompleted) return;
          if (_lost) return finished.complete();
          margin = Timer(_margin, () {
            if (!finished.isCompleted) finished.complete();
          });
        }),
      );
      _checkDrained();
      await finished.future;
      limit.cancel();
      margin?.cancel();
    }
    _stop();
    await _radio.stop();
  }
}
