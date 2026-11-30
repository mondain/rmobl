import 'package:flutter/services.dart';

import 'ptt_identity.dart';

/// The push-to-talk identity, kept by IdentityStore.kt or IdentityStore.swift.
class ChannelSecretStore implements SecretStore {
  const ChannelSecretStore();

  static const _channel = MethodChannel('org.gregoire.rmobl/identity');

  @override
  Future<Uint8List?> read() => _channel.invokeMethod<Uint8List>('read');

  @override
  Future<void> write(Uint8List secret) =>
      _channel.invokeMethod<void>('write', secret);

  @override
  Future<void> copy(String text) => _channel.invokeMethod<void>('copy', text);
}
