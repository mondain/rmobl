import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/native_licenses.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('native library licenses are listed with their texts', () async {
    registerNativeLicenses();

    final texts = <String, String>{};
    await for (final entry in LicenseRegistry.licenses) {
      for (final package in entry.packages) {
        texts[package] = entry.paragraphs.map((p) => p.text).join('\n');
      }
    }

    expect(texts['Reticulum-C'], contains('reticulum-c contributors'));
    expect(texts['Monocypher'], contains('Loup Vaillant'));
    expect(texts['libopus'], contains('Xiph.Org'));
    expect(texts['usb-serial-for-android'], contains('Mike Wakerly'));
    expect(texts['Codec2'], contains('LESSER GENERAL PUBLIC LICENSE'));
    expect(texts['WebRTC audio processing'], contains('The WebRTC project'));
    expect(texts['WebRTC audio processing'], contains('patent license'));
    expect(texts['WebRTC audio processing'], contains('Julien Pommier'));
    expect(texts['WebRTC audio processing'], contains('Takuya OOURA'));
    expect(texts['Abseil'], contains('Apache License'));
    expect(texts['bzip2'], contains('Julian R Seward'));
  });

  test('says where the source of each MPL library is', () async {
    registerNativeLicenses();
    final lock = File('pubspec.lock').readAsStringSync();

    for (final package in ['bluez', 'dbus']) {
      final version = RegExp(
        '\n  $package:\n(?:    .*\n)*?    version: "([^"]+)"',
      ).firstMatch(lock)![1]!;
      final texts = <String>[
        await for (final entry in LicenseRegistry.licenses)
          if (entry.packages.contains(package))
            entry.paragraphs.map((p) => p.text).join(' '),
      ];
      expect(
        texts.join(' '),
        contains('https://pub.dev/packages/$package/versions/$version'),
      );
    }
  });
}
