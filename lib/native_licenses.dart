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
  'WebRTC audio processing': 'assets/licenses/webrtc.txt',
  'Abseil': 'assets/licenses/abseil.txt',
  'bzip2': 'assets/licenses/bzip2.txt',
};

/// Dart packages under the Mozilla Public License, which requires saying where
/// their source can be had. Flutter lists their license texts itself.
const _mplPackages = {'bluez': '0.9.0', 'dbus': '0.8.1'};

void registerNativeLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final MapEntry(key: name, value: file) in _licenseFiles.entries) {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await rootBundle.loadString(file));
    }
    for (final MapEntry(key: name, value: version) in _mplPackages.entries) {
      yield LicenseEntryWithLineBreaks(
        [name],
        'RMobl uses $name $version unmodified. Its source code is available '
        'under the Mozilla Public License 2.0 from '
        'https://pub.dev/packages/$name/versions/$version',
      );
    }
  });
}
