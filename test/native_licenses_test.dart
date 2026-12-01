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
  });
}
