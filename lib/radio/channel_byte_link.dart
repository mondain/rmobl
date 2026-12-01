import 'dart:async';

import 'package:flutter/services.dart';

import 'byte_link.dart';

/// The bytes of the device that platform code has open: received on [data],
/// and written and closed through [methods].
class ChannelByteLink implements ByteLink {
  ChannelByteLink(this._methods, EventChannel data) {
    _received = data.receiveBroadcastStream().listen(
      (bytes) => _incoming.add(bytes as Uint8List),
      onError: (Object error) => _incoming.addError(error),
      // Not awaited: it only completes once the listener has it.
      onDone: () => unawaited(_incoming.close()),
    );
  }

  final MethodChannel _methods;
  final _incoming = StreamController<Uint8List>();
  late final StreamSubscription<Object?> _received;
  Future<void>? _closing;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> write(Uint8List bytes) =>
      _methods.invokeMethod<void>('write', bytes);

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    await _received.cancel();
    unawaited(_incoming.close());
    await _methods.invokeMethod<void>('close');
  }
}
