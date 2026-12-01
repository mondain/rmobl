# RNode Connections, Stage 1 (USB on Android) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Choose between a server and a USB RNode for push-to-talk, and over the radio see peers, call and accept, with no voice.

**Architecture:** The existing Dart RNode driver gets a `PacketTransport` wrapper. `PttSession` is handed a `PttConnection` describing how to open it, its bitrate, its timing and whether it carries voice. Android only moves USB serial bytes.

**Tech Stack:** Flutter 3.47.0, Dart, C (`native/ptt_bridge.c` over Reticulum-C), Kotlin, `com.github.mik3y:usb-serial-for-android` (MIT, JitPack).

**Spec:** `docs/superpowers/specs/2026-11-30-rnode-connections-design.md`

This plan is stage 1 of the spec's section 7.6. Stages 2 (Bluetooth on Android) and 3 (Bluetooth on iOS) get their own plans after stage 1 has run on hardware.

## Global Constraints

- Flutter 3.47.0; `pubspec.lock` does not change (no new Dart packages).
- No default transmit values. Nothing transmits before frequency, bandwidth, spreading factor, coding rate and power are entered and the connect button is pressed.
- TCP behaves as today: same timing, same timeouts, immediate disconnect.
- No audio is sent or played on a radio connection.
- Timing, server / radio: heartbeat 30 s / 5 min; silent peer dropped after 100 s / 16 min; caller asks again every 2 s / 10 s; caller waits 30 s / 90 s.
- Bitrate: `SF * (4 / CR) * bandwidth / 2^SF`. SF8, 500 kHz, CR 5 is 12500.
- Radio link establishment: 6000 ms plus one 500 byte packet at the bitrate, plus 6000 ms per hop.
- Disconnect over radio: wait for the estimated air time plus 2 s, at most 10 s, then radio off.
- The app never raises an airtime limit by itself.
- Warn when the bitrate is under 5000 bit/s (planner's threshold for the spec's "slower settings").
- Sideband and LXST source stay out of the inputs.
- Commits: no emoji, no co-author or "generated with" lines. Imports, not qualified names.

## Review Focus

- USB cable pulled while connected: disconnected with "The radio was disconnected.", port released, connecting again works (Tasks 2 and 4).
- A radio that never sends READY: the queue stays bounded and disconnect still finishes within 10 s (Task 2).
- Disconnect, or leaving the app, while the radio is still being opened: the radio ends up off and the port closed (Task 4).
- Connect pressed again while disconnecting: ignored, never two open radios (Task 4).
- Blank or mistyped radio fields, or a damaged saved settings file: a form error or empty fields, never a transmit with a guessed value (Task 5).

---

### Task 1: Bitrate, airtime limits and READY in the RNode driver

**Files:**
- Create: `lib/radio/air.dart`
- Modify: `lib/radio/radio_settings.dart`, `lib/radio/rnode.dart`
- Test: `test/radio/rnode_test.dart`

**Interfaces:**
- Produces: `int radioBitrate(RadioSettings settings)` in `air.dart`; `RadioSettings(... , double? airtimeShort, double? airtimeLong)` in percent; `Stream<void> get ready` on `RNode`, one event per READY (`0x0f`).

- [ ] **Step 1: Write the failing tests**

```dart
test('computes the on-air bitrate as Reticulum does', () {
  expect(radioBitrate(const RadioSettings(frequency: 920000000, bandwidth: 500000,
      spreadingFactor: 8, codingRate: 5, txPower: 2)), 12500);
  expect(radioBitrate(const RadioSettings(frequency: 920000000, bandwidth: 125000,
      spreadingFactor: 7, codingRate: 5, txPower: 2)), 5469);
});
test('sends airtime limits before the radio goes on', () async { /* with
  airtimeShort: 1.5, airtimeLong: 10: frame 0x0b carries [0x00, 0x96], frame 0x0c
  carries [0x03, 0xe8], both written before frame 0x06 */ });
test('sends no airtime limit unless one is given', () async { /* no 0x0b or 0x0c */ });
test('rejects an airtime limit outside 0 to 100', () { /* settings.problem for 0 and 101
  is 'Airtime limits must be above 0 and at most 100 percent' */ });
test('reports each READY', () async { /* device.reply(0x0f, [1]) twice: two events */ });
```

- [ ] **Step 2: Run** `flutter test test/radio/rnode_test.dart`. Expected: FAIL (`radioBitrate` undefined).
- [ ] **Step 3: Implement.** Integer formula, rounded: `(sf * 4 * bandwidth + den ~/ 2) ~/ den` with `den = codingRate << sf`, at least 1. Limits are hundredths of a percent, 16-bit big-endian, sent without waiting for an echo.
- [ ] **Step 4: Run** `flutter test test/radio`. Expected: PASS, web radio screen tests included.
- [ ] **Step 5: Commit** "Add bitrate, airtime limits and READY to the RNode driver".

### Task 2: RNode as a packet transport

**Files:**
- Create: `lib/radio/rnode_transport.dart`
- Modify: `lib/network/packet_transport.dart`, `lib/radio/rnode.dart` (`RNodeException implements ConnectionException`)
- Test: `test/radio/rnode_transport_test.dart`; extend `test/radio/fake_rnode.dart` with `bool answersReady`

**Interfaces:**
- Consumes: `RNode.send`, `RNode.packets`, `RNode.ready`, `RNode.stop`.
- Produces: `class ConnectionException implements Exception { const ConnectionException(String message); final String message; }` in `packet_transport.dart`.
- Produces: `class RNodeTransport implements PacketTransport { RNodeTransport(RNode radio, {required int bitrate}); static const maxQueued = 32; static Duration readyWait(int bitrate); }`. `packets` ends when the radio is lost. `close()` completes only once the radio is off.

- [ ] **Step 1: Write the failing tests** (use `testWidgets` and `tester.pump(duration)` for time, as `ptt_session_test.dart` does)

```dart
test('waits at least 30 s for READY, longer on slow settings', () {
  expect(RNodeTransport.readyWait(12500), const Duration(seconds: 30));
  expect(RNodeTransport.readyWait(293), greaterThan(const Duration(seconds: 54)));
});
// Names and what each asserts:
// 'delivers received packets'                  data frames come out of packets
// 'writes one packet per READY'                two sends: one 0x00 frame until READY, then two
// 'goes on after a lost READY'                 answersReady: false; second frame after 30 s
// 'drops the oldest when the queue is full'    40 sends unanswered: the first in flight,
//                                              then only the newest 32 are ever written
// 'turns the radio off after queued packets'   close(): data frames precede 0x06 [0]
// 'waits for air time before the radio is off' one 500 byte packet at 1000 bit/s: 0x06 [0]
//                                              not written before 6 s, written by 7 s
// 'closes within 10 s without READY'           answersReady: false, 5 queued: off by 10 s
// 'ends the packet stream when unplugged'      device.unplug(): onDone, close() completes,
//                                              device.closed
// 'refuses to send once closed'                send throws StateError
```

- [ ] **Step 2: Run** `flutter test test/radio/rnode_transport_test.dart`. Expected: FAIL (file missing).
- [ ] **Step 3: Implement.** `readyWait` is the longer of 30 s and `4 * 500 * 8000 ~/ bitrate` ms. Keep `busyUntil = max(now, busyUntil) + bytes * 8 / bitrate` for each frame written; `close()` writes what is queued, waits until `busyUntil + 2 s`, with 10 s for the whole call, then `radio.stop()`.
- [ ] **Step 4: Run** `flutter test test/radio`. Expected: PASS.
- [ ] **Step 5: Commit** "Carry Reticulum packets over an RNode".

### Task 3: Tell the node its bitrate

**Files:**
- Modify: `native/ptt_bridge.h`, `native/ptt_bridge.c`, `native/ptt_smoke.c`, `lib/native/ptt_node.dart`
- Test: `native/ptt_smoke.c`, `integration_test/ptt_test.dart` (unchanged calls keep working)

**Interfaces:**
- Produces: `rmobl_ptt *rmobl_ptt_create(const uint8_t *key, uint32_t bitrate);` where 0 means today's 10000000.
- Produces: `NativePttNode(Uint8List identity, {int bitrate = 0})`.

- [ ] **Step 1: Write the failing smoke checks.** Pass `0` at every existing `rmobl_ptt_create`. Add a pair created with bitrate 1200 (one 500 byte packet is 3333 ms): after a call whose link request is dropped, no `RMOBL_PTT_UNLINKED` at 14 s and one by 17 s. For the answering side, drop the proof and everything after: the answerer still holds its link at 14 s (a second caller gets no answer) and has released it by 17 s. Keep one check that a bitrate 0 caller gives up between 11 s and 13 s.
- [ ] **Step 2: Run** `cmake -S native -B build/native -DCMAKE_BUILD_TYPE=Debug && cmake --build build/native --parallel && ctest --test-dir build/native --output-on-failure`. Expected: build FAILS (too many arguments).
- [ ] **Step 3: Implement.** Store the bitrate and give it to `rnc_node_add_interface`. First hop time is `6000 + 500 * 8 * 1000 / bitrate` ms. The caller already calls `rnc_link_configure_establishment` with a fixed 6000. The answerer must call it too, after `rnc_link_new` and before `rnc_link_accept`, only when the bitrate is below 10000000, so TCP keeps its 30 s.
- [ ] **Step 4: Run** the command from step 2. Expected: all tests pass.
- [ ] **Step 5: Commit** "Time push-to-talk links by the interface bitrate".

### Task 4: Connections in the session

**Files:**
- Create: `lib/ptt/ptt_connection.dart`, `lib/ptt/radio_connection.dart`
- Modify: `lib/ptt/ptt_session.dart`, `lib/ptt/ptt_platform_io.dart`, `test/ptt_fakes.dart`
- Test: `test/ptt_radio_session_test.dart`

**Interfaces:**
- Consumes: Tasks 1 to 3.
- Produces:

```dart
class PttTiming {
  const PttTiming({required this.heartbeat, required this.silent,
      required this.askAgain, required this.answer});
  final Duration heartbeat, silent, askAgain, answer;
  static const server = ...; // 30 s, 100 s, 2 s, 30 s
  static const radio = ...;  // 5 min, 16 min, 10 s, 90 s
}
class PttConnection {
  const PttConnection({required this.open, this.bitrate = 0, this.timing = PttTiming.server,
      this.radio = false, this.lostMessage = 'The connection closed.'});
  final Future<PacketTransport> Function() open;
}
PttConnection radioConnection(Future<ByteLink> Function() link, RadioSettings settings,
    {Duration settle = const Duration(seconds: 2)});  // radio: true, PttTiming.radio,
    // radioBitrate(settings), lostMessage 'The radio was disconnected.'
```

- `PttSession`: `createNode` becomes `PttNode Function(Uint8List identity, int bitrate)`; add `Future<void> open(PttConnection)`, `bool get overRadio`, `void announce()`; `PttState` gains `disconnecting`. `connect(host, port)` keeps its signature and calls `open`.

- [ ] **Step 1: Write the failing tests** with a harness connection whose transport is a `FakeTransport` that can hold `close()` open

```dart
// 'gives the node the radio bitrate'            createNode receives 12500; 0 for a server
// 'keeps server timing as before'               existing ptt_session_test.dart passes unchanged
// 'sends heartbeats every 5 minutes'            no 'here' at 4:59, one at 5:00
// 'drops a silent peer after 16 minutes'        listed at 15:59, gone at 16:00
// 'asks again every 10 s and waits 90 s'        pttAsk cadence; caller declined at 90 s
// 'does not record over radio'                  startTalking: audio.captures 0, message
//                                               'Talking is not available over radio yet.'
// 'does not play audio that arrives over radio' pttAudio payload: audio.started 0
// 'says it is linked without offering to talk'  'Linked. Talking is not available over radio yet.'
// 'announce() sends an announce'                only while connected
// 'shows disconnecting until the radio is off'  state disconnecting, then disconnected;
//                                               'leaving' sent before close
// 'ignores connect while disconnecting'         open() not called a second time
// 'abandons a radio that opens after disconnect' transport.closed once open completes
// 'reports a lost radio'                        stream done: 'The radio was disconnected.'
// 'shows why the radio did not open'            ConnectionException('No RNode answered'):
//                                               message 'No RNode answered.'
```

Add one test in the same file for `radioConnection` with `FakeRNode` and `settle: Duration.zero`: `open()` returns an `RNodeTransport` and the device was configured.

- [ ] **Step 2: Run** `flutter test test/ptt_radio_session_test.dart`. Expected: FAIL (`PttConnection` undefined).
- [ ] **Step 3: Implement.** Replace the `_ticksPer*`, `_ticksSilent` and `_answerTime` constants with values from the open connection (250 ms ticks); `_ticksPerAnswer` stays. A server disconnect stays synchronous. A radio disconnect sends "leaving" and hangs up, sets `disconnecting`, stops the ticker, ignores input, and awaits `transport.close()`; `dispose()` does not wait. Wire `createNode` to `NativePttNode(identity, bitrate: bitrate)`.
- [ ] **Step 4: Run** `flutter test`. Expected: PASS.
- [ ] **Step 5: Commit** "Let push-to-talk run over a described connection".

### Task 5: Choosing the connection

**Files:**
- Create: `lib/radio/serial_devices.dart`, `lib/ptt/connection_settings.dart`, `lib/ptt/radio_fields.dart`
- Modify: `lib/ptt/ptt_panel.dart`, `lib/main.dart`, `lib/storage/app_storage.dart`
- Test: `test/ptt_connection_screen_test.dart`; `FakeSerialDevices` in `test/ptt_fakes.dart`

**Interfaces:**
- Consumes: `PttSession.open/announce/overRadio`, `radioConnection`.
- Produces: `typedef SerialDevice = ({int id, String name});` and `abstract interface class SerialDevices { Future<List<SerialDevice>> list(); Future<ByteLink> open(SerialDevice device); }`, whose `open` throws `ConnectionException`.
- Produces: `StorageEntry.connection('connection.json', 'rmobl.connection.v1')`; `class ConnectionSettings` holding the kind (`server` or `usbRadio`), host, port, device name and the radio fields as typed text, with `toJson`/`fromJson`; `RmoblApp(serialDevices: SerialDevices?)`.

Copy:

- Choice: **Server**, **USB radio**. Without `SerialDevices` (iOS) there is no choice, as today.
- Fields: `Frequency (MHz)`, `Bandwidth (kHz)`, `Spreading factor`, `Coding rate (4/x)`, `TX power (dBm)`, `Short airtime limit % (optional)`, `Long airtime limit % (optional)`; under them `Reticulum-C firmware applies only the smaller limit, over an hour.`
- Device list with a **Refresh** button; empty: `No USB device found.`
- Warning under 5000 bit/s: `At these settings, presence messages may use up the radio's airtime limit.`
- Buttons: `Connect to radio`, `Disconnect from radio`, `Disconnecting` (disabled), `Announce again` (radio, connected only).

- [ ] **Step 1: Write the failing tests**

```dart
// 'offers a USB radio only where serial devices exist'
// 'connects to the chosen device with the entered settings'  FakeRNode sees 920 MHz,
//     500 kHz, SF8, CR5, 2 dBm from fields '920', '500', '8', '5', '2'
// 'does not open anything with a blank field'                'Required'; opens == 0
// 'does not accept 920,5 as a frequency'                     'Enter a number'; opens == 0
// 'shows the radio\'s own objection'                         SF 13: 'Spreading factor must be 5 to 12'
// 'warns about slow settings'                                SF 10, 125 kHz shows; SF 8, 500 kHz not
// 'asks for a device before connecting'                      'Choose a USB device.'
// 'disables talk over radio'                                 Hold to talk disabled once linked
// 'announces again only when pressed'
// 'remembers the last connection without connecting'         new app, same storage: fields filled,
//     opens == 0
// 'starts empty when the saved file is damaged'              '{"kind":3' leaves radio fields empty
```

- [ ] **Step 2: Run** `flutter test test/ptt_connection_screen_test.dart`. Expected: FAIL (no `serialDevices` parameter).
- [ ] **Step 3: Implement.** Save the settings when connect is pressed. Select the saved device by name if it is listed. The existing talk button stays disabled when `session.overRadio`. Leave `lib/radio/radio_screen.dart` as it is.
- [ ] **Step 4: Run** `flutter analyze && flutter test`. Expected: no issues, all pass.
- [ ] **Step 5: Commit** "Choose between a server and a USB radio".

### Task 6: USB serial on Android

**Files:**
- Create: `android/app/src/main/kotlin/org/gregoire/rmobl/UsbSerial.kt`, `lib/radio/channel_usb_serial.dart`
- Modify: `android/build.gradle.kts` (JitPack, limited with `content { includeGroup("com.github.mik3y") }`), `android/app/build.gradle.kts` (dependency `com.github.mik3y:usb-serial-for-android:3.11.0`), `AndroidManifest.xml` (`android.hardware.usb.host`, `required="false"`), `MainActivity.kt`, `lib/ptt/ptt_platform.dart`, `ptt_platform_io.dart`, `ptt_platform_stub.dart`, `lib/main.dart`, `lib/native_licenses.dart`, `assets/licenses/`
- Test: `test/radio/channel_usb_serial_test.dart`

**Interfaces:**
- Consumes: `SerialDevices`, `ByteLink`.
- Produces: method channel `org.gregoire.rmobl/usb` with `list` (returns `[{"id": int, "name": String}]`), `open` (`{"id": int}`, asks permission), `write` (bytes), `close`; event channel `org.gregoire.rmobl/usb/data` carrying received bytes and ending when the device is lost; error codes `gone`, `permission`, `driver`, `open`. `SerialDevices? defaultSerialDevices()`, non-null on Android only.

- [ ] **Step 1: Write the failing channel tests** with a mock messenger: `list` maps to `SerialDevice`s; each error code becomes a `ConnectionException` with, in order, `The USB device is no longer attached`, `USB permission was refused`, `This USB device is not supported`, `Could not open the USB device`; bytes reach `incoming`; the end of the event stream closes `incoming`; `close` is invoked once.
- [ ] **Step 2: Run** `flutter test test/radio/channel_usb_serial_test.dart`. Expected: FAIL (file missing).
- [ ] **Step 3: Implement.** Before pinning, confirm 3.11.0 is the library's current release; add its MIT licence to the app's licence list. One open port at a time; 115200 8N1 with DTR and RTS asserted; reads and writes off the main thread; the permission `PendingIntent` names the app's package; close on `ACTION_USB_DEVICE_DETACHED` and in `cleanUpFlutterEngine`.
- [ ] **Step 4: Run** `flutter analyze && flutter test && flutter build apk --debug`. Expected: all pass, APK built.
- [ ] **Step 5: Commit** "Reach a USB RNode from Android".

### Task 7: Documentation and bench test

**Files:**
- Modify: `README.md`

- [ ] **Step 1: Update the README:** connection choice, USB radio setup (Reticulum-C boards: `mode rnode`), radio timing and its limits from spec 7.3, no voice over radio, and the new dependency. State that nothing is confirmed on hardware yet.
- [ ] **Step 2: Bench test with the user** (needs the user's hardware and their go-ahead before anything transmits): T-Echo and XIAO nRF52840 in `mode rnode`, one per Android phone, `adb` over Wi-Fi; 920 MHz or the user's frequency, 500 kHz, SF8, CR 5, the user's power. Check: connect, both listed, call, accept, "Linked", disconnect noticed, cable pulled, and the server connection still talks.
- [ ] **Step 3: Record in the README only what was observed,** then commit "Document push-to-talk over a USB RNode".
