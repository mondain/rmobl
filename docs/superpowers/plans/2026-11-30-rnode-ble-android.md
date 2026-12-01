# RNode over Bluetooth LE on Android (stage 2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Push-to-talk on Android can use a paired RNode over Bluetooth LE, as it can use one on USB.

**Architecture:** A new Android class moves bytes over the Nordic UART service behind the same method and event channel shape as USB. The Dart side reuses `SerialDevices`, `ByteLink`, `radioConnection` and the radio form; the panel gains a third choice.

**Tech Stack:** Flutter 3.47.0, Kotlin `BluetoothGatt` (no new dependency).

**Spec:** `docs/superpowers/specs/2026-11-30-rnode-connections-design.md` (stage 2 of 7.6; details in 7.5).

**Order of stages:** the spec tests each stage on hardware before the next. On 2026-11-30 the user chose to start stage 2 first, because the T-Echo was not seen on the phone's USB port. Branch `rnode-ble-android` is cut from `rnode-connections` (PR #17, unmerged).

## Global Constraints

- Flutter 3.47.0; `pubspec.lock` does not change.
- No default transmit values. Nothing transmits before frequency, bandwidth, spreading factor, coding rate and power are entered and the connect button is pressed.
- Nothing connects or transmits by itself.
- TCP and USB behave as they do now.
- Choice labels: **Server**, **USB radio**, **Bluetooth radio**. Button: **Connect to radio** / **Disconnect from radio**.
- Nordic UART service `6e400001-b5a3-f393-e0a9-e50e24dcca9e`; write to `...0002`, notifications from `...0003`. Writes are split to the negotiated MTU less three bytes. The link is paired.
- Android lists devices already paired in system settings. No scanning, no pairing from the app, no location or scan permission.
- A Bluetooth permission prompt must not drop an attempt to connect.
- Sideband and LXST source stay out of the inputs.
- Commits: no emoji, no co-author or "generated with" lines. Imports, not qualified names.

## Decisions made here (the spec leaves them open)

- Devices offered: paired devices whose name starts with `RNode` and that are not Bluetooth Classic only.
- Writes use write-with-response, one GATT operation at a time. This paces the nRF52 firmware, whose receive buffer is 256 bytes.
- A failed or unanswered write ends the link, as a lost radio does.
- A GATT connection has 20 s to become usable.
- No settle delay before talking to a radio over Bluetooth (USB keeps 2 s).
- Another app can share the same Bluetooth link on Android, and the app cannot tell. The README says to close other apps that use the radio.

## Review Focus

- Permission refused or Bluetooth switched off: the screen says which, not "no radio found".
- Switching between **USB radio** and **Bluetooth radio** while a list is loading: one kind's devices never appear under the other.
- The link drops while connected (seen on this T-Echo with another app): the app returns to disconnected, and connecting again works without **Refresh**.
- Three choices on a 360 dp wide phone: no overflow.
- **Disconnect** while Bluetooth is still connecting: the radio is not turned on, and the next attempt works.

---

### Task 1: Radio devices with text ids

**Files:**
- Create: `lib/radio/channel_byte_link.dart`
- Modify: `lib/radio/serial_devices.dart`, `lib/radio/channel_usb_serial.dart`, `test/ptt_fakes.dart`, `test/radio/channel_usb_serial_test.dart`, `test/ptt_connection_screen_test.dart`

**Interfaces:**
- Produces:
  - `typedef SerialDevice = ({String id, String name});`
  - `SerialDevices`: `String get missing;` (message when the chosen device is gone), `list()` may throw `ConnectionException`, `open(SerialDevice)` unchanged.
  - `class ChannelByteLink implements ByteLink { ChannelByteLink(MethodChannel methods, EventChannel data); }` with today's `_UsbLink` behaviour, calling `write` and `close` on `methods`.
  - The USB channel protocol is unchanged: Kotlin still sends and receives an `int` id.

- [ ] **Step 1: Change the tests.** Fakes and expectations use text ids (`'1'`, `'2'`, `'7'`, `'9'`). `FakeSerialDevices` gets `String missing = 'The USB device is no longer attached';` and `Object? listFailure;` which `list()` throws when set. Add to `channel_usb_serial_test.dart`:

```dart
test('names what is missing', () {
  expect(usb.missing, 'The USB device is no longer attached');
});
```

The existing assertion `{'id': 7}` for `open` stays.

- [ ] **Step 2:** `flutter test test/radio/channel_usb_serial_test.dart test/ptt_connection_screen_test.dart`. Expected: compile failure (`String` is not `int`, no `missing`).
- [ ] **Step 3: Implement.** `openChosen` throws `ConnectionException(devices.missing)`. `ChannelUsbSerial.list` uses `'${device['id']}'`; `open` sends `int.parse(device.id)`.
- [ ] **Step 4:** `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit "Give radio devices text ids".

### Task 2: Bluetooth channel in Dart

**Files:**
- Create: `lib/radio/channel_ble_serial.dart`
- Test: `test/radio/channel_ble_serial_test.dart`

**Interfaces:**
- Consumes: `ChannelByteLink`, `SerialDevices`.
- Produces: `class ChannelBleSerial implements SerialDevices { const ChannelBleSerial(); }` on channels `org.gregoire.rmobl/ble` and `org.gregoire.rmobl/ble/data`.
  - `list` returns maps `{'id': String address, 'name': String}`.
  - `open` takes `{'id': String}`; `write` takes bytes; `close` takes nothing.
  - `missing` is `'The radio is no longer paired'`.
  - Error codes, from `list` and `open`, become `ConnectionException`:

| code | message |
|---|---|
| `permission` | Bluetooth permission was refused |
| `off` | Bluetooth is off |
| `unsupported` | This device has no Bluetooth LE |
| `unpaired` | The radio is not paired. Pair it in the phone's Bluetooth settings |
| `unreachable` | Could not reach the radio over Bluetooth |
| `service` | This device has no RNode Bluetooth service |
| anything else | Could not open the radio |

- [ ] **Step 1: Write the tests**, in the style of `channel_usb_serial_test.dart`: `lists the paired radios` (`[(id: 'CF:00:00:00:00:01', name: 'RNode 0001')]`); one test per table row for `open`; `says why the radios cannot be listed` (`list` throws `off` and `permission`); `carries bytes both ways`; `ends the incoming bytes when the radio is lost`; `closes once`.
- [ ] **Step 2:** `flutter test test/radio/channel_ble_serial_test.dart`. Expected: compile failure, the file does not exist.
- [ ] **Step 3:** Implement `ChannelBleSerial`.
- [ ] **Step 4:** Same command. Expected: all pass.
- [ ] **Step 5:** Commit "Add the Bluetooth radio channel".

### Task 3: The Bluetooth radio choice

**Files:**
- Modify: `lib/ptt/connection_settings.dart`, `lib/ptt/ptt_panel.dart`, `lib/main.dart`, `test/ptt_connection_screen_test.dart`

**Interfaces:**
- Consumes: `SerialDevices`, `radioConnection(link, settings, settle:)`.
- Produces:
  - `enum ConnectionKind { server, usbRadio, bluetoothRadio }`
  - `ConnectionSettings.bluetoothDevice` (`String`, `''`), saved beside `device`, which stays the USB name.
  - `RmoblApp(bluetoothDevices: SerialDevices?)`, passed to `PttPanel(bluetooth:)`.

- [ ] **Step 1: Write the widget tests** (a second `FakeSerialDevices` named `bluetooth`, with `RNode 0001` and `missing = 'The radio is no longer paired'`):
  - `offers a Bluetooth radio only where the platform has one`
  - `offers a Bluetooth radio without a USB one` (segments follow each platform object separately)
  - `connects to the chosen Bluetooth radio` (`bluetooth.opened` is it, `serial.opens` is 0, button reads `Disconnect from radio`)
  - `says that no paired RNode was found`: text `No paired RNode found. Pair it in the phone's Bluetooth settings.`
  - `says why the radios cannot be listed`: `listFailure = const ConnectionException('Bluetooth is off')` shows `Bluetooth is off` and not the "No paired RNode" text; `Refresh` after clearing it lists the radio
  - `asks for a Bluetooth radio before connecting`: `Choose a Bluetooth radio.`
  - `shows only the devices of the chosen kind`: `list()` of USB held with a `Completer`, switch to Bluetooth, complete; `T-Echo` is absent
  - `remembers the Bluetooth radio apart from the USB one`: reopen the app; kind, radio and settings are filled in, and nothing is opened
  - `fits three choices on a narrow phone`: view 360x800 logical, `tester.takeException()` is null
- [ ] **Step 2:** `flutter test test/ptt_connection_screen_test.dart`. Expected: compile failure, no `bluetoothDevices`.
- [ ] **Step 3: Implement.** One radio block serves both kinds. Changing kind clears the list, the chosen device and the problem; a list result is dropped if the kind changed while it loaded. A `ConnectionException` from `list` is shown where the empty text goes. Bluetooth connects with `radioConnection(..., settle: Duration.zero)`. The segmented button appears when either platform object is present.
- [ ] **Step 4:** `flutter test` and `flutter analyze`. Expected: all pass, no issues.
- [ ] **Step 5:** Commit "Offer a Bluetooth radio".

### Task 4: Android Bluetooth LE

**Files:**
- Create: `android/app/src/main/kotlin/org/gregoire/rmobl/BleSerial.kt`
- Modify: `android/app/src/main/AndroidManifest.xml`, `.../MainActivity.kt`, `lib/ptt/ptt_platform.dart`, `lib/ptt/ptt_platform_io.dart`, `lib/ptt/ptt_platform_stub.dart`, `lib/main.dart`

**Interfaces:**
- Consumes: the channel protocol and error codes of Task 2.
- Produces:
  - `class BleSerial(activity: Activity, messenger: BinaryMessenger)` with `dispose()` and `onPermissionResult(requestCode: Int, grantResults: IntArray)`.
  - `SerialDevices? defaultBluetoothDevices()`: `ChannelBleSerial()` on Android with native libraries, otherwise null.

**Behaviour of `BleSerial`** (all state on the main thread; GATT callbacks are posted to it):
- Permission: on API 31+, `list` asks for `BLUETOOTH_CONNECT` if needed and answers when the user does. Its request code differs from `VoiceAudio`'s.
- `list`: `unsupported` without an adapter or LE, `off` when disabled.
- `open`: `unpaired` unless the address is in the bonded list. Then `connectGatt(autoConnect = false, TRANSPORT_LE)`, request MTU 517, discover services, find the three UUIDs (`service` if absent), enable notifications and write the CCCD. Success only after that write succeeds. Authentication or encryption status gives `unpaired`; disconnect or 20 s gives `unreachable`. A new `open` ends an unfinished one.
- `write`: queued in order, split to MTU less 3 (20 until the MTU is known), write-with-response, next chunk on `onCharacteristicWrite`. Each method result completes after its last chunk. A failed write or 5 s without the callback ends the link.
- `close`: after queued writes finish (so radio-off arrives), disconnect and close the GATT.
- Loss: `STATE_DISCONNECTED`, or the adapter turning off (`ACTION_STATE_CHANGED`), ends the event stream and fails pending writes.
- Use the API 33 forms of write and notification where available, the older ones below it.

Manifest:

```xml
<!-- For an RNode radio on Bluetooth LE that is already paired. -->
<uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30"/>
<uses-permission android:name="android.permission.BLUETOOTH_CONNECT"/>
<uses-feature android:name="android.hardware.bluetooth_le" android:required="false"/>
```

- [ ] **Step 1:** Write `BleSerial.kt`, wire it in `MainActivity` (create, dispose, permission result), add the manifest entries and `defaultBluetoothDevices()`. There is no Android unit test setup here; this task is checked by building and by Task 5 on the phone.
- [ ] **Step 2:** `flutter test && flutter analyze && flutter build apk --release`. Expected: tests pass, no issues, APK built.
- [ ] **Step 3: Check without transmitting.** Install on the Pixel. **Bluetooth radio** asks for permission, lists `RNode 23B8`; with Bluetooth off it says `Bluetooth is off`; **Connect to radio** with empty settings marks them Required.
- [ ] **Step 4:** Commit "Reach an RNode over Bluetooth on Android".

### Task 5: Documentation and bench test

**Files:**
- Modify: `README.md`

- [ ] **Step 1: Update the README:** pairing (`set ble.pin`, pair in system settings), the third choice, the permission, and closing other apps that use the radio. State only what has been tried.
- [ ] **Step 2: Bench test with the user.** Needs their go-ahead, frequency, coding rate, TX power and an antenna before anything transmits; Sideband closed or disconnected from the radio. One phone and the T-Echo: connect (detect and settings accepted), **Announce again**, disconnect and reconnect, board switched off while connected, **Disconnect** during connecting.
- [ ] **Step 3: With a second radio,** when available: both listed, call, accept, "Linked", disconnect noticed.
- [ ] **Step 4:** Record in the README only what was observed, then commit "Document push-to-talk over a Bluetooth RNode".
