# Radio push-to-talk on iOS: design

Status: draft, awaiting approval.

This is stage 3 of the
[RNode connections design](2026-11-30-rnode-connections-design.md), extended with
the voice of the [radio voice design](2026-11-30-radio-voice-design.md). Both
stand except where this says otherwise: it replaces the radio voice design's
"Codec2 is not built for iOS", and the pairing and device listing parts of the
connections design are detailed here.

## 1. Intent

An iPhone does over a radio what Android does: connects to an RNode over
Bluetooth LE, finds and links peers, and carries push-to-talk, with Codec2 where
Opus does not fit. The user will not tag a release until it does.

## 2. Goals

- **Bluetooth radio** in **Push to talk** on iOS, with announce, peers, call,
  accept or decline, noticing a peer leave, and **Hold to talk**.
- The same voice modes as Android, Codec2 included, chosen the same way.
- Android, the server connection and the web app behave as before, except that
  **Disconnect** also ends a Bluetooth connection still being made (7.1).

Done means a bench test between an iPhone with one radio and an Android phone
with another, at SF8 and 500 kHz: each step in the first goal, speech understood
in both directions (Codec2 3200), and **About** on the iPhone showing the
Reticulum, Opus and Codec2 libraries working.

## 3. Non-goals

- USB radios on iOS.
- App Store or TestFlight distribution. It comes later; the user builds from
  source for now. Codec2's LGPL terms must be settled before then.
- Background operation: the app still disconnects when hidden.
- Testing Opus over the air, range, or radios paired to several phones.
- ESP32 boards (Heltec and the like). As in the connections design, the T-Echo
  and XIAO are the boards that must pass; ESP32 stays untried.
- Changes to the radio protocol, voice format or mode choice.
- Firmware changes. If one is needed, it is raised with the user first.

## 4. Anti-goals

- Asking for Bluetooth permission before the operator chooses **Bluetooth
  radio**.
- Transmitting before settings are entered and **Connect to radio** pressed, or
  audio without **Hold to talk**.
- A live device list or changes to how Android lists radios.

## 5. Constraints

- iOS 15 or newer, ARM64 devices and Apple silicon simulators.
- Flutter 3.47.0, `pubspec.lock` unchanged, no new Flutter or Swift packages.
- Swift is compiled and tested only on the user's Mac. The development machine
  here cannot build iOS.
- iOS gives apps no list of paired devices and no Bluetooth address, only an
  identifier of its own for each peripheral.
- Both Reticulum-C firmware builds advertise the Nordic UART service and require
  authenticated pairing with the operator's six digit PIN. The nRF52 build
  guards both notifications and writes. The ESP32 build guards only writes, and
  asks for pairing as soon as the phone connects.
- The simulator has no Bluetooth.

## 6. Approaches

How the radio is chosen:

- **A. Scan when the list is refreshed.** The shared device interface and screen
  stay. A radio switched on after the scan needs **Refresh**.
- **B. A live list.** Radios appear as found, but the shared interface, the
  screen and Android change.

**Chosen by the user: A.**

How Bluetooth is reached was decided in the connections design: our own code,
CoreBluetooth in Swift. A Flutter plugin was rejected there.

## 7. Design

### 7.1 The Bluetooth channel

A Swift class answers the same channels as `BleSerial.kt`
(`org.gregoire.rmobl/ble` and `/ble/data`) with the same methods (`list`, `open`,
`write`, `close`) and the same error codes, so `ChannelBleSerial` serves both
platforms. The central manager is made at the first `list`, which is when iOS
asks for permission; `NSBluetoothAlwaysUsageDescription` says why.

- **list** waits for Bluetooth to report its state, including while the
  permission prompt is up, then scans for the UART service for 3 seconds. It
  returns what it found plus peripherals the iPhone already holds connected with
  that service, whose names start with `RNode`, sorted by name. The identifier
  is the peripheral's UUID.
- **open** connects, finds the two characteristics, subscribes, and then writes
  one KISS frame delimiter, which the radio ignores. It succeeds only once that
  write does, so the link is paired on either firmware (author's call). iOS asks
  for the PIN the first time. The limit is 60 s, to allow typing it (author's
  call; Android keeps 20 s).
- **write** sends with response, one at a time, in pieces no larger than the
  negotiated MTU less three, with a 5 s limit each.
- **close** waits for queued writes. Called while a connection is still being
  made, it ends that attempt at once and fails it.
- A lost link, Bluetooth switched off, or permission withdrawn ends the data
  stream.

**Disconnect while connecting** (author's call). Today nothing tells the
platform: `close` is only called once `open` has returned, and giving up only
sets a flag. The shared code changes so that giving up during the scan or the
connection calls `close` at once. Android needs a fix with it, because its
`close` during an `open` never answers that `open`, which would block later
connects. This also ends Android's up to 20 s wait.

**Connect to radio** lists again before opening, as now, so it can take up to
3 s longer than on Android (author's call).

### 7.2 What the user sees

- The connection choice on iOS is **Server** and **Bluetooth radio**.
- While scanning, the screen shows what it shows while listing today.
- Messages that mention Android's settings are worded for iOS:

| Code | iOS message |
| --- | --- |
| `permission` | Bluetooth permission was refused. Allow it for RMobl in Settings |
| `off` | Bluetooth is off |
| `unpaired` | The radio did not pair. Check the PIN; if the radio was reset, forget it in Settings > Bluetooth |
| `unreachable` | Could not reach the radio over Bluetooth |
| `service` | This device has no RNode Bluetooth service |
| chosen radio not found | The radio was not found. Check that it is on and nearby |

- The PIN prompt must not drop the attempt to connect.

### 7.3 Codec2

- `RMOBL_BUILD_CODEC2` is on for iOS and still off for the web.
- `tool/build_ios_native.sh` builds it with the other libraries. Only the parts
  of Codec2 the app calls need to be linked, and the build must not fail on
  names it shares with the other libraries.
- Codec2 builds a code generator that runs on the build machine. That step has
  only been exercised with Android's cross build, and may need handling for
  Xcode.
- It is linked into the app like the other libraries (user's choice for source
  builds). The source and build script in the repository let anyone rebuild with
  a changed Codec2.
- The self-check and **About** report Codec2 on iOS. Its licence is listed there.

### 7.4 Audio

`VoiceAudio.swift` is not expected to change: radio voice reaches it as the same
20 ms frames. Radio voice arrives in bursts of up to 1.5 s, which it has not
played before, so the bench test listens for gaps and clipped starts.

### 7.5 Documents

The README gains iOS in the radio sections and states what was and was not
tried. Its feature table still says voice over an RNode on Android is "not yet
tried"; that is corrected in the same change.

### 7.6 Order of work

1. Codec2 in the iOS build, with the self-check.
2. Ending a connection attempt, in the shared code and on Android.
3. The Swift Bluetooth channel, iOS messages and the connection choice.
4. Build on the Mac, then the bench test, then the documents.

### 7.7 Testing

- Dart unit and widget tests for the platform messages, the choices offered, and
  giving up during a connection.
- **Disconnect** while connecting is tried on the Android phone too.
- CI on Linux cannot build iOS. The Swift code and the iOS native build are
  verified on the Mac, and nothing is called done on iOS before that.
- Bench as in section 2, plus: wrong PIN, **Disconnect** while connecting, radio
  switched off while connected, and reconnect without a PIN prompt. Needs the
  user's go-ahead before transmitting.

## 8. Left to the builder

Swift file layout, how platform wording is chosen in Dart, how the iOS build
links Codec2 and runs its code generator, and wording not given above.
