import 'dart:typed_data';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/main.dart';
import 'package:rmobl/network/packet_transport.dart';
import 'package:rmobl/radio/serial_devices.dart';
import 'package:rmobl/storage/app_storage.dart';

import 'ptt_fakes.dart';

const warning =
    "At these settings, presence messages may use up the radio's airtime limit.";
const noVoice = 'Voice is not available at these settings.';
const noLimit =
    'No airtime limit is set: the radio may allow under a minute of talking '
    'an hour.';
const nonePaired =
    "No paired RNode found. Pair it in the phone's Bluetooth settings.";
const rnode = (id: 'CF:00:00:00:00:01', name: 'RNode 0001');

void main() {
  late PttHarness harness;
  late FakeSerialDevices serial;
  late FakeSerialDevices bluetooth;
  late Map<StorageEntry, String> saved;

  setUp(() => saved = {});

  Future<void> open(
    WidgetTester tester, {
    bool withSerial = true,
    bool withBluetooth = true,
    Size size = const Size(800, 3000),
    SerialDevices? usb,
  }) async {
    harness = PttHarness();
    serial = FakeSerialDevices();
    bluetooth = FakeSerialDevices()
      ..devices = [rnode]
      ..missing = 'The radio is no longer paired'
      ..noneFound = nonePaired;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final storage = AppStorage(
      read: (entry) async => saved[entry],
      write: (entry, contents) async => saved[entry] = contents,
    );
    // A new key each time, so that an app opened again starts afresh.
    await tester.pumpWidget(
      RmoblApp(
        key: UniqueKey(),
        createPtt: () => harness.session,
        contactsStore: MemoryContactsStore(),
        storage: storage,
        serialDevices: withSerial ? usb ?? serial : null,
        bluetoothDevices: withBluetooth ? bluetooth : null,
      ),
    );
    await tester.tap(find.text('Push to talk'));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextFormField, label);

  String textOf(WidgetTester tester, String label) =>
      tester.widget<TextFormField>(field(label)).controller!.text;

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pump();
  }

  Future<void> fill(
    WidgetTester tester, {
    String frequency = '920',
    String bandwidth = '500',
    String spreadingFactor = '8',
  }) async {
    await tester.enterText(field('Frequency (MHz)'), frequency);
    await tester.enterText(field('Bandwidth (kHz)'), bandwidth);
    await tester.enterText(field('Spreading factor'), spreadingFactor);
    await tester.enterText(field('Coding rate (4/x)'), '5');
    await tester.enterText(field('TX power (dBm)'), '2');
    await tester.pump();
  }

  /// Chooses the USB radio and its first device, and fills in the settings.
  Future<void> prepare(WidgetTester tester) async {
    await tap(tester, 'USB radio');
    await tap(tester, 'T-Echo');
    await fill(tester);
  }

  Future<void> connect(WidgetTester tester) async {
    await tap(tester, 'Connect to radio');
    await tester.pump(const Duration(seconds: 3));
  }

  Future<void> disconnect(WidgetTester tester) async {
    await tap(tester, 'Disconnect from radio');
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
  }

  /// The data frames written to the radio, as text.
  List<String> transmitted() => [
    for (final frame in serial.radio.written)
      if (frame.command == 0x00) String.fromCharCodes(frame.data),
  ];

  testWidgets('says when it is still preparing to be discoverable', (
    tester,
  ) async {
    await open(tester);
    harness.stored.clear();
    await tester.enterText(find.widgetWithText(TextField, 'Host'), 'hub');
    await tap(tester, 'Connect to server');

    expect(find.textContaining('Preparing to be discoverable'), findsOneWidget);

    harness.searches.single.complete(Uint8List.fromList([local, 2]));
    await tester.pump();

    expect(find.textContaining('Preparing to be discoverable'), findsNothing);
    await tap(tester, 'Disconnect from server');
  });

  testWidgets('offers a USB radio only where serial devices exist', (
    tester,
  ) async {
    await open(tester, withSerial: false);
    expect(find.text('USB radio'), findsNothing);
    expect(find.text('Connect to server'), findsOneWidget);

    await open(tester);
    expect(find.text('USB radio'), findsOneWidget);
    expect(find.text('Server'), findsOneWidget);
  });

  testWidgets('connects to the chosen device with the entered settings', (
    tester,
  ) async {
    await open(tester);
    await prepare(tester);
    await connect(tester);

    final sent = {for (final f in serial.radio.written) f.command: f.data};
    expect(sent[0x01], [0x36, 0xd6, 0x16, 0x00]);
    expect(sent[0x02], [0x00, 0x07, 0xa1, 0x20]);
    expect(sent[0x03], [2]);
    expect(sent[0x04], [8]);
    expect(sent[0x05], [5]);
    expect(harness.usedBitrate, 12500);
    expect(find.text(localHex), findsOneWidget);
    expect(find.textContaining('Voice: Codec2 3200'), findsOneWidget);
    await disconnect(tester);
    expect(find.text('Connect to radio'), findsOneWidget);
    expect(serial.radio.closed, isTrue);
  });

  testWidgets('does not open anything with a blank field', (tester) async {
    await open(tester);
    await prepare(tester);
    await tester.enterText(field('TX power (dBm)'), '');
    await tap(tester, 'Connect to radio');

    expect(find.text('Required'), findsOneWidget);
    expect(serial.opens, 0);
  });

  testWidgets('does not accept 920,5 as a frequency', (tester) async {
    await open(tester);
    await prepare(tester);
    await tester.enterText(field('Frequency (MHz)'), '920,5');
    await tap(tester, 'Connect to radio');

    expect(find.text('Enter a number'), findsOneWidget);
    expect(serial.opens, 0);
  });

  testWidgets("shows the radio's own objection", (tester) async {
    await open(tester);
    await prepare(tester);
    await tester.enterText(field('Spreading factor'), '13');
    await tap(tester, 'Connect to radio');

    expect(find.text('Spreading factor must be 5 to 12'), findsOneWidget);
    expect(serial.opens, 0);
  });

  testWidgets('warns about slow settings', (tester) async {
    await open(tester);
    await tap(tester, 'USB radio');
    await fill(tester);
    expect(find.text(warning), findsNothing);

    await fill(tester, bandwidth: '125', spreadingFactor: '10');

    expect(find.text(warning), findsOneWidget);
  });

  testWidgets('asks for a device before connecting', (tester) async {
    await open(tester);
    await tap(tester, 'USB radio');
    await fill(tester);
    await tap(tester, 'Connect to radio');

    expect(find.text('Choose a USB device.'), findsOneWidget);
    expect(serial.opens, 0);
  });

  testWidgets('says when there is no device, and looks again', (tester) async {
    await open(tester);
    serial.devices = [];
    await tap(tester, 'USB radio');
    await tap(tester, 'Refresh');
    expect(find.text('No USB device found.'), findsOneWidget);

    serial.devices = [(id: '3', name: 'Heltec')];
    await tap(tester, 'Refresh');

    expect(find.text('Heltec'), findsOneWidget);
  });

  /// Linked to [peer] over the radio, with these settings.
  Future<void> link(
    WidgetTester tester, {
    String bandwidth = '500',
    String spreadingFactor = '8',
    String airtime = '',
  }) async {
    await open(tester);
    await tap(tester, 'USB radio');
    await tap(tester, 'T-Echo');
    await fill(tester, bandwidth: bandwidth, spreadingFactor: spreadingFactor);
    await tester.enterText(field('Long airtime limit % (optional)'), airtime);
    await connect(tester);
    serial.radio.reply(0x00, announceFrom(peer));
    await tester.pump();
    await tap(tester, peerHex);
    serial.radio.reply(0x00, linked(peer));
    serial.radio.reply(0x00, payload([3]));
    await tester.pumpAndSettle();
    // The offer to save the peer just linked.
    await tap(tester, 'Cancel');
    await tester.pumpAndSettle();
  }

  Future<void> hold(WidgetTester tester) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Hold to talk')),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await tester.pump();
  }

  testWidgets('talks over radio, saying how voice is coded', (tester) async {
    await link(tester);

    expect(find.text('Voice: Codec2 3200, about 1.3 s behind'), findsOneWidget);
    expect(find.text(noLimit), findsOneWidget);
    expect(find.text(noVoice), findsNothing);
    await hold(tester);

    expect(harness.audio.captures, 1);
    expect(harness.radioCodecs, hasLength(1));
    await disconnect(tester);
  });

  testWidgets('says while talking that the radio cannot keep up', (
    tester,
  ) async {
    const behind = 'The radio cannot keep up.';
    await link(tester);
    // From now the radio takes one packet and then nothing more.
    serial.radio.answersReady = false;
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Hold to talk')),
    );
    await tester.pump(const Duration(milliseconds: 200));
    // Packets of 38 frames: one goes, two wait and the rest are dropped.
    void speak(int packets) {
      for (var i = 0; i < packets * 38; i++) {
        harness.audio.speak(1);
      }
    }

    speak(1);
    await tester.pump();
    expect(find.text('Talking'), findsOneWidget);
    speak(4);
    await tester.pump();
    expect(find.text(behind), findsOneWidget);

    // Once packets are taken again, so is the audio.
    for (var i = 0; i < 4; i++) {
      serial.radio.reply(0x0f, [1]);
      await tester.pump();
    }
    speak(1);
    await tester.pump();
    expect(find.text(behind), findsNothing);
    expect(find.text('Talking'), findsOneWidget);

    await gesture.up();
    await tester.pump();
    await disconnect(tester);
  });

  testWidgets('says nothing of airtime once a limit is set', (tester) async {
    await link(tester, airtime: '10');

    expect(find.textContaining('Voice: Codec2 3200'), findsOneWidget);
    expect(find.text(noLimit), findsNothing);
    await disconnect(tester);
  });

  testWidgets('disables talk where the settings carry no voice', (
    tester,
  ) async {
    await link(tester, bandwidth: '125', spreadingFactor: '9');

    expect(find.text(noVoice), findsOneWidget);
    expect(
      find.text('Linked. Voice is not available at these settings.'),
      findsOneWidget,
    );
    await hold(tester);

    expect(harness.audio.captures, 0);
    await disconnect(tester);
  });

  testWidgets('announces again only when pressed', (tester) async {
    await open(tester);
    expect(find.text('Announce again'), findsNothing);
    await prepare(tester);
    await connect(tester);
    expect(transmitted(), ['announce']);

    await tester.pump(const Duration(minutes: 1));
    expect(transmitted(), ['announce']);
    await tap(tester, 'Announce again');
    await tester.pump();

    expect(transmitted(), ['announce', 'announce']);
    await disconnect(tester);
  });

  testWidgets('remembers the last connection without connecting', (
    tester,
  ) async {
    await open(tester);
    await prepare(tester);
    await connect(tester);
    await disconnect(tester);

    await open(tester);

    expect(textOf(tester, 'Frequency (MHz)'), '920');
    expect(textOf(tester, 'TX power (dBm)'), '2');
    expect(serial.opens, 0);
    // The device is chosen again, so connecting needs one press.
    await connect(tester);
    expect(serial.opens, 1);
    await disconnect(tester);
  });

  testWidgets('starts empty when the saved file is damaged', (tester) async {
    saved[StorageEntry.connection] = '{"kind":3';
    await open(tester);
    await tap(tester, 'USB radio');

    expect(textOf(tester, 'Frequency (MHz)'), '');
    expect(textOf(tester, 'TX power (dBm)'), '');
  });

  testWidgets('connects again after the radio is replugged', (tester) async {
    await open(tester);
    await prepare(tester);
    await connect(tester);
    serial.radio.unplug();
    await tester.pump();
    expect(find.text('The radio was disconnected.'), findsOneWidget);

    // Android gives a replugged device a new number.
    serial.devices = [(id: '9', name: 'T-Echo'), (id: '2', name: 'XIAO')];
    await connect(tester);

    expect(serial.opened, (id: '9', name: 'T-Echo'));
    expect(find.text(localHex), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('says when the chosen radio has gone', (tester) async {
    await open(tester);
    await prepare(tester);
    serial.devices = [];

    await connect(tester);

    expect(find.text('The USB device is no longer attached.'), findsOneWidget);
    expect(serial.opens, 0);
  });

  testWidgets('offers a Bluetooth radio only where the platform has one', (
    tester,
  ) async {
    await open(tester, withBluetooth: false);
    expect(find.text('Bluetooth radio'), findsNothing);

    await open(tester);
    expect(find.text('Bluetooth radio'), findsOneWidget);
  });

  testWidgets('offers a Bluetooth radio without a USB one', (tester) async {
    await open(tester, withSerial: false);

    expect(find.text('Server'), findsOneWidget);
    expect(find.text('USB radio'), findsNothing);
    expect(find.text('Bluetooth radio'), findsOneWidget);
  });

  testWidgets('connects to the chosen Bluetooth radio', (tester) async {
    await open(tester);
    await tap(tester, 'Bluetooth radio');
    await tap(tester, 'RNode 0001');
    await fill(tester);
    await connect(tester);

    expect(bluetooth.opened, rnode);
    expect(serial.opens, 0);
    expect(find.text('Disconnect from radio'), findsOneWidget);
    expect(find.text(localHex), findsOneWidget);
    await disconnect(tester);
    expect(bluetooth.radio.closed, isTrue);
  });

  testWidgets('says that no paired RNode was found', (tester) async {
    await open(tester);
    bluetooth.devices = [];
    await tap(tester, 'Bluetooth radio');
    await tester.pump();

    expect(find.text(nonePaired), findsOneWidget);
    expect(find.text('No USB device found.'), findsNothing);
  });

  testWidgets("says what the platform says of finding no radio", (
    tester,
  ) async {
    await open(tester);
    bluetooth
      ..devices = []
      ..noneFound = 'No RNode found nearby.';
    await tap(tester, 'Bluetooth radio');
    await tester.pump();

    expect(find.text('No RNode found nearby.'), findsOneWidget);
    expect(find.text(nonePaired), findsNothing);
  });

  testWidgets('says why the radios cannot be listed', (tester) async {
    await open(tester);
    bluetooth.listFailure = const ConnectionException('Bluetooth is off');
    await tap(tester, 'Bluetooth radio');
    await tester.pump();

    expect(find.text('Bluetooth is off'), findsOneWidget);
    expect(find.text(nonePaired), findsNothing);

    bluetooth.listFailure = null;
    await tap(tester, 'Refresh');
    await tester.pump();

    expect(find.text('Bluetooth is off'), findsNothing);
    expect(find.text('RNode 0001'), findsOneWidget);
  });

  testWidgets('asks for a Bluetooth radio before connecting', (tester) async {
    await open(tester);
    await tap(tester, 'Bluetooth radio');
    await fill(tester);
    await tap(tester, 'Connect to radio');

    expect(find.text('Choose a Bluetooth radio.'), findsOneWidget);
    expect(bluetooth.opens, 0);
  });

  testWidgets('shows only the devices of the chosen kind', (tester) async {
    final slow = SlowSerialDevices();
    await open(tester, usb: slow);
    await tap(tester, 'USB radio');
    await tap(tester, 'Bluetooth radio');
    await tester.pump();

    slow.listing.complete([(id: '1', name: 'T-Echo')]);
    await tester.pump();

    expect(find.text('T-Echo'), findsNothing);
    expect(find.text('RNode 0001'), findsOneWidget);
  });

  testWidgets('remembers the Bluetooth radio apart from the USB one', (
    tester,
  ) async {
    await open(tester);
    await prepare(tester);
    await connect(tester);
    await disconnect(tester);
    await tap(tester, 'Bluetooth radio');
    await tester.pump();
    await tap(tester, 'RNode 0001');
    await connect(tester);
    await disconnect(tester);

    await open(tester);

    expect(textOf(tester, 'Frequency (MHz)'), '920');
    expect(bluetooth.opens, 0);
    await connect(tester);
    expect(bluetooth.opened, rnode);
    await disconnect(tester);
    await tap(tester, 'USB radio');
    await tester.pump();
    await connect(tester);
    expect(serial.opened, (id: '1', name: 'T-Echo'));
    await disconnect(tester);
  });

  testWidgets('ends a Bluetooth connection still being made', (tester) async {
    await open(tester);
    await tap(tester, 'Bluetooth radio');
    await tap(tester, 'RNode 0001');
    await fill(tester);
    bluetooth.holdOpen = Completer<void>();
    await connect(tester);

    await tap(tester, 'Disconnect from radio');

    expect(bluetooth.cancels, 1);
    expect(find.text('Connect to radio'), findsOneWidget);

    await connect(tester);
    expect(find.text(localHex), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('fits three choices on a narrow phone', (tester) async {
    await open(tester, size: const Size(360, 800));

    expect(find.text('Bluetooth radio'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// Devices whose list arrives only when the test says so.
class SlowSerialDevices extends FakeSerialDevices {
  final listing = Completer<List<SerialDevice>>();

  @override
  Future<List<SerialDevice>> list() => listing.future;
}
