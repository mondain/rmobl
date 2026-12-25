@TestOn('linux')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/ptt/ptt_platform.dart';

void main() {
  test('Linux can talk live', () => expect(defaultPtt(), isNotNull));

  test('Linux offers USB and Bluetooth radios', () {
    expect(defaultSerialDevices(), isNotNull);
    expect(defaultBluetoothDevices(), isNotNull);
  });
}
