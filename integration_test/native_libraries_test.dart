import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rmobl/native/native_check.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('the packaged native libraries load and run', () async {
    expect(await checkNativeLibraries(), (reticulum: true, opus: true, codec2: true));
  });
}
