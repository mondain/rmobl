@TestOn('linux')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/ptt/ptt_platform.dart';

void main() {
  test('Linux can talk live', () => expect(defaultPtt(), isNotNull));

  test('Linux offers no radios', () {
    expect(defaultSerialDevices(), isNull);
    expect(defaultBluetoothDevices(), isNull);
  });
}
