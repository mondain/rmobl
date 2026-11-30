import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'app_storage.dart';

final defaultAppStorage = fileAppStorage(getApplicationSupportDirectory);

AppStorage fileAppStorage(
  Future<Directory> Function() locateDirectory,
) => AppStorage(
  read: (entry) async {
    final directory = await locateDirectory();
    try {
      return await File('${directory.path}/${entry.fileName}').readAsString();
    } on PathNotFoundException {
      return null;
    }
  },
  write: (entry, contents) async {
    final directory = await locateDirectory();
    await directory.create(recursive: true);
    final staging = await directory.createTemp('.rmobl-');
    try {
      final pending = File('${staging.path}/${entry.fileName}');
      await pending.writeAsString(contents, flush: true);
      await pending.rename('${directory.path}/${entry.fileName}');
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // The staging directory is disposable. The rename determines success.
      }
    }
  },
);
