import 'dart:async';
import 'dart:typed_data';

import '../network/packet_transport.dart';
import 'byte_link.dart';
import 'kiss.dart';
import 'radio_settings.dart';

// Command bytes of the RNode serial protocol.
const _data = 0x00;
const _frequency = 0x01;
const _bandwidth = 0x02;
const _txPower = 0x03;
const _spreadingFactor = 0x04;
const _codingRate = 0x05;
const _radioState = 0x06;
const _detect = 0x08;
const _leave = 0x0a;
const _airtimeShort = 0x0b;
const _airtimeLong = 0x0c;
const _ready = 0x0f;
const _rssi = 0x23;
const _snr = 0x24;
const _platform = 0x48;
const _mcu = 0x49;
const _firmware = 0x50;
const _reset = 0x55;
const _error = 0x90;

const _detectRequest = 0x73;
const _detectReply = 0x46;

/// The largest Reticulum packet.
const _maxPacket = 500;

class RNodeException implements ConnectionException {
  const RNodeException(this.message);

  @override
  final String message;

  @override
  String toString() => message;
}

typedef RadioPacket = ({Uint8List data, int? rssi, double? snr});

/// An RNode used as a LoRa modem.
class RNode {
  RNode._(this._link);

  final ByteLink _link;
  final _decoder = KissDecoder();
  final _packets = StreamController<RadioPacket>();
  final _readiness = StreamController<void>.broadcast();
  late final StreamSubscription<Uint8List> _subscription;
  void Function(KissFrame)? _onReply;
  Completer<void>? _waiting;
  bool _open = true;
  int? _lastRssi;
  double? _lastSnr;

  /// Received packets. Ends with an [RNodeException] if the radio is lost.
  Stream<RadioPacket> get packets => _packets.stream;

  /// One event each time the radio says it can take another packet.
  Stream<void> get ready => _readiness.stream;

  /// Detects the device on [link] and turns its radio on with [settings].
  /// Closes [link] on failure. [settle] allows for boards that restart when
  /// their port is opened. Once [cancelled] returns true, nothing more is set
  /// and the radio is not turned on.
  static Future<RNode> start(
    ByteLink link,
    RadioSettings settings, {
    Duration settle = const Duration(seconds: 2),
    Duration timeout = const Duration(seconds: 5),
    bool Function()? cancelled,
  }) async {
    void proceed() {
      if (cancelled?.call() ?? false) throw const RNodeException('Cancelled');
    }

    final radio = RNode._(link);
    radio._subscription = link.incoming.listen(
      radio._receive,
      onError: (Object _) => radio._lose('The serial connection failed'),
      onDone: () => radio._lose('The radio was disconnected'),
    );
    try {
      final problem = settings.problem;
      if (problem != null) throw RNodeException(problem);
      await Future<void>.delayed(settle);
      proceed();
      await radio._identify(timeout);
      proceed();
      await radio._configure(settings, timeout, proceed);
      return radio;
    } catch (_) {
      await radio.stop();
      rethrow;
    }
  }

  Future<void> send(Uint8List packet) async {
    if (!_open) throw const RNodeException('The radio is not connected');
    if (packet.isEmpty || packet.length > _maxPacket) {
      throw const RNodeException('Invalid packet size');
    }
    await _command(_data, packet);
  }

  /// Turns the radio off and closes the port. Safe to call more than once.
  Future<void> stop() async {
    if (!_open) return;
    _open = false;
    try {
      await _command(_radioState, [0]);
      await _command(_leave, [0xff]);
    } catch (_) {
      // The port may already be gone.
    }
    await _close();
  }

  Future<void> _identify(Duration timeout) async {
    var detected = false;
    List<int>? version;
    final reply = _expect((frame) {
      final (:command, :data) = frame;
      if (command == _detect && data.isNotEmpty) {
        detected = data.first == _detectReply;
      } else if (command == _firmware && data.length >= 2) {
        version = data;
      }
      return detected && version != null;
    });
    await _command(_detect, [_detectRequest]);
    await _command(_firmware, [0]);
    await _command(_platform, [0]);
    await _command(_mcu, [0]);
    await reply.timeout(
      timeout,
      onTimeout: () => throw const RNodeException('No RNode answered'),
    );
    final [major, minor, ...] = version!;
    if (major < 1 || (major == 1 && minor < 52)) {
      throw RNodeException(
        'RNode firmware $major.$minor is too old, 1.52 or newer is required',
      );
    }
  }

  Future<void> _configure(
    RadioSettings settings,
    Duration timeout,
    void Function() proceed,
  ) async {
    final wanted = <int, (String, List<int>)>{
      _frequency: ('frequency', _uint32(settings.frequency)),
      _bandwidth: ('bandwidth', _uint32(settings.bandwidth)),
      _txPower: ('TX power', [settings.txPower]),
      _spreadingFactor: ('spreading factor', [settings.spreadingFactor]),
      _codingRate: ('coding rate', [settings.codingRate]),
      _radioState: ('radio state', [1]),
    };
    final pending = wanted.keys.toSet();
    final reply = _expect((frame) {
      final expected = wanted[frame.command]?.$2;
      if (expected != null && _matches(frame.command, expected, frame.data)) {
        pending.remove(frame.command);
      }
      return pending.isEmpty;
    });
    for (final MapEntry(key: command, value: (_, data)) in wanted.entries) {
      // The limits must be in place before anything can be transmitted.
      if (command == _radioState) {
        await _limitAirtime(settings);
        proceed();
      }
      await _command(command, data);
    }
    await reply.timeout(
      timeout,
      onTimeout: () => throw RNodeException(
        'The radio did not accept the '
        '${pending.map((command) => wanted[command]!.$1).join(', ')}',
      ),
    );
  }

  /// Not waited for: not every firmware echoes these.
  Future<void> _limitAirtime(RadioSettings settings) async {
    for (final (command, percent) in [
      (_airtimeShort, settings.airtimeShort),
      (_airtimeLong, settings.airtimeLong),
    ]) {
      if (percent == null) continue;
      final hundredths = (percent * 100).round();
      await _command(command, [(hundredths >> 8) & 0xff, hundredths & 0xff]);
    }
  }

  static bool _matches(int command, List<int> expected, List<int> actual) {
    if (expected.length != actual.length) return false;
    if (command == _frequency) {
      // Some radios round to their frequency register step.
      return (_fromUint32(expected) - _fromUint32(actual)).abs() <= 100;
    }
    for (var i = 0; i < expected.length; i++) {
      if (expected[i] != actual[i]) return false;
    }
    return true;
  }

  static List<int> _uint32(int value) => [
    (value >> 24) & 0xff,
    (value >> 16) & 0xff,
    (value >> 8) & 0xff,
    value & 0xff,
  ];

  static int _fromUint32(List<int> bytes) =>
      bytes.fold(0, (value, byte) => value * 256 + byte);

  /// Completes once [done] accepts a reply.
  Future<void> _expect(bool Function(KissFrame) done) {
    final waiting = _waiting = Completer<void>();
    // The caller may fail before it starts to wait.
    waiting.future.ignore();
    _onReply = (frame) {
      if (!waiting.isCompleted && done(frame)) waiting.complete();
    };
    return waiting.future;
  }

  Future<void> _command(int command, List<int> data) =>
      _link.write(kissEncode(command, data));

  void _receive(Uint8List bytes) {
    for (final frame in _decoder.add(bytes)) {
      if (!_open) return;
      final (:command, :data) = frame;
      if (command == _error ||
          (command == _reset && data.firstOrNull == 0xf8)) {
        _lose('The radio reported a failure');
      } else if (command == _rssi && data.isNotEmpty) {
        _lastRssi = data.first - 157;
      } else if (command == _snr && data.isNotEmpty) {
        _lastSnr = data.first.toSigned(8) * 0.25;
      } else if (command == _data && data.isNotEmpty) {
        _packets.add((data: data, rssi: _lastRssi, snr: _lastSnr));
        _lastRssi = _lastSnr = null;
      } else if (command == _ready) {
        _readiness.add(null);
      } else {
        _onReply?.call(frame);
      }
    }
  }

  void _lose(String reason) {
    if (!_open) return;
    _open = false;
    final failure = RNodeException(reason);
    final waiting = _waiting;
    if (waiting != null && !waiting.isCompleted) {
      waiting.completeError(failure);
    } else {
      _packets.addError(failure);
    }
    unawaited(_close());
  }

  Future<void> _close() async {
    // Not awaited: neither future completes without an active listener.
    unawaited(_subscription.cancel());
    unawaited(_packets.close());
    unawaited(_readiness.close());
    try {
      await _link.close();
    } catch (_) {
      // Nothing more can be done with a lost port.
    }
  }
}
