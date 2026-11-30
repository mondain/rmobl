import 'package:web/web.dart' as web;

import 'app_storage.dart';

final defaultAppStorage = AppStorage(
  read: (entry) async => web.window.localStorage.getItem(entry.browserKey),
  write: (entry, contents) async =>
      web.window.localStorage.setItem(entry.browserKey, contents),
);
