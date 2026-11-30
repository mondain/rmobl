import 'dart:io';

import 'package:flutter/services.dart';

import 'identity_file.dart';

/// Files chosen with the system picker, through IdentityStore.kt or IdentityStore.swift.
class ChannelIdentityFiles implements IdentityFiles {
  const ChannelIdentityFiles();

  static const _channel = MethodChannel('org.gregoire.rmobl/identity');

  @override
  Future<Uint8List?> pick() => _channel.invokeMethod<Uint8List>('pick');

  @override
  Stream<List<int>> gunzip(Stream<List<int>> compressed) =>
      gzip.decoder.bind(compressed);
}
