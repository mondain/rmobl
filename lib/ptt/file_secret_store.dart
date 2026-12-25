import 'dart:io';

import 'package:flutter/services.dart';

import 'ptt_identity.dart';

/// The push-to-talk identity on Linux, in a file only its owner can read. It is
/// not encrypted, like the identity files of `rnsd`.
class FileSecretStore implements SecretStore {
  const FileSecretStore(this._locateDirectory);

  final Future<Directory> Function() _locateDirectory;

  static const _name = 'ptt_identity';

  @override
  Future<Uint8List?> read() async {
    final directory = await _locateDirectory();
    try {
      return await File('${directory.path}/$_name').readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> write(Uint8List secret) async {
    final directory = await _locateDirectory();
    await directory.create(recursive: true);
    // Only the owner can enter a new temporary directory, so the key is never
    // readable by others, even before its own mode is set.
    final staging = await directory.createTemp('.rmobl-');
    try {
      final pending = await File('${staging.path}/$_name').create();
      final mode = await Process.run('chmod', ['600', pending.path]);
      if (mode.exitCode != 0) {
        throw FileSystemException(
          'Could not protect the identity',
          pending.path,
        );
      }
      await pending.writeAsBytes(secret, flush: true);
      await pending.rename('${directory.path}/$_name');
    } finally {
      await staging.delete(recursive: true);
    }
  }

  @override
  Future<void> copy(String text) =>
      Clipboard.setData(ClipboardData(text: text));
}
