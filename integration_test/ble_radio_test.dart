import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rmobl/network/packet_transport.dart';
import 'package:rmobl/radio/channel_ble_serial.dart';
import 'package:rmobl/radio/serial_devices.dart';

// Needs an iPhone, an RNode that is on and nearby, Bluetooth permission already
// granted and the radio already paired, because a test cannot answer the
// permission prompt or type the PIN. Run with only this file, from a state
// where the radio has been connected once. Without a radio it is skipped.
// Nothing is transmitted beyond the radio's own link check.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const bluetooth = ChannelBleSerial(ios: true);
  const patience = Duration(seconds: 20);

  Future<SerialDevice?> radio() async {
    final found = await bluetooth.list().timeout(patience);
    if (found.isEmpty) {
      markTestSkipped('No RNode found');
      return null;
    }
    return found.first;
  }

  testWidgets('giving up a connection ends it, and the next one works', (
    _,
  ) async {
    final chosen = await radio();
    if (chosen == null) return;

    // Give up at once, then try again at once, as Disconnect and Connect do.
    for (var round = 0; round < 3; round++) {
      final first = bluetooth.open(chosen);
      final refused = expectLater(first, throwsA(isA<ConnectionException>()));
      await bluetooth.cancel();
      await refused.timeout(patience);

      final second = await bluetooth.open(chosen).timeout(patience);
      await second.close().timeout(patience);
    }
  });

  testWidgets('a radio paired once opens again without a prompt', (_) async {
    final chosen = await radio();
    if (chosen == null) return;

    for (var round = 0; round < 3; round++) {
      // A PIN prompt would hold this past the limit.
      final link = await bluetooth.open(chosen).timeout(patience);
      await link.close().timeout(patience);
    }
  });

  testWidgets('closing with nothing open answers', (_) async {
    await bluetooth.cancel().timeout(patience);
  });
}
