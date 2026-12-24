import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rmobl/native/native_check.dart';
import 'package:rmobl/native/ptt_node.dart';
import 'package:rmobl/native/reticulum_node.dart';
import 'package:rmobl/native/stamp.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('the packaged native libraries load and run', () async {
    expect(await checkNativeLibraries(), (
      reticulum: true,
      opus: true,
      codec2: true,
    ));
  });

  test('a stamp is found, taken, and only by its own identity', () async {
    final node = NativePttNode(NativePttNode.newIdentity());
    final other = NativePttNode(NativePttNode.newIdentity());
    final watch = Stopwatch()..start();

    final stamp = await findStamp(node.stampMaterial);
    debugPrint('Stamp found in ${watch.elapsedMilliseconds} ms');

    expect(node.setStamp(stamp), isTrue);
    expect(other.setStamp(stamp), isFalse);
    node.close();
    other.close();
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('the plain announce carries a stamp once one is found', () async {
    final node = ReticulumNode.instance..start();
    final unstamped = node.announce(DateTime.now()).length;

    for (var i = 0; i < 600; i++) {
      if (node.announce(DateTime.now()).length > unstamped) break;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    expect(node.announce(DateTime.now()).length, unstamped + 18);
  }, timeout: const Timeout(Duration(minutes: 6)));
}
