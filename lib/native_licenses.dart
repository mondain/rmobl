import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// C libraries built by `native/CMakeLists.txt`, and the Android library for USB
/// serial. Flutter only collects the licenses of Dart packages, so these are
/// registered by hand. Update the texts in `assets/licenses/` when a pinned
/// version changes.
const _licenseFiles = {
  'Reticulum-C': 'assets/licenses/reticulum-c.txt',
  'Monocypher': 'assets/licenses/monocypher.txt',
  'libopus': 'assets/licenses/libopus.txt',
  'usb-serial-for-android': 'assets/licenses/usb-serial-for-android.txt',
  'Codec2': 'assets/licenses/codec2.txt',
};

void registerNativeLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final MapEntry(key: name, value: file) in _licenseFiles.entries) {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await rootBundle.loadString(file));
    }
  });
}
