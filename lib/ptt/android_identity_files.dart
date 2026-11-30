import 'dart:io';

import 'package:flutter/services.dart';

import 'identity_file.dart';

/// Files chosen with Android's picker, through IdentityStore.kt.
class AndroidIdentityFiles implements IdentityFiles {
  const AndroidIdentityFiles();

  static const _channel = MethodChannel('org.gregoire.rmobl/identity');

  @override
  Future<Uint8List?> pick() => _channel.invokeMethod<Uint8List>('pick');

  @override
  Stream<List<int>> gunzip(Stream<List<int>> compressed) =>
      gzip.decoder.bind(compressed);
}
