# Push-to-talk over an RNode: design

Status: approved 2026-11-30.

## 1. Intent

Push-to-talk can only reach other devices through a Reticulum node on TCP. Let
the operator choose how it connects, and add an RNode LoRa modem, on USB or
Bluetooth LE, as a second kind of connection.

This first stage is about the connection: seeing who is there, calling and
accepting. It carries no voice over radio.

## 2. Goals

- In **Push to talk**, choose **Server**, **USB radio** or **Bluetooth radio**,
  and switch between them while disconnected.
- Over a radio: announce, list peers, call, accept or decline, and notice when
  a peer leaves, between two phones that each have their own RNode.
- The same identity, destination, contacts and caller approval on every
  connection type.
- TCP behaves as it does today.

Done means a bench test at SF8 and 500 kHz: two phones, the two first boards, each step in the second goal,
on Android over USB, then over Bluetooth, then with an iPhone over Bluetooth.

## 3. Non-goals

- Voice over radio, live or recorded. **Hold to talk** is disabled on a radio
  connection and says why.
- More than one connection at a time, or bridging radio and server.
- Peers reached through a transport node, whether multi-hop radio or a mix of
  radio and server peers. It may work; it is not tested or promised.
- Bluetooth Classic (the user's boards all have Bluetooth LE), RNode over
  Wi-Fi, and multi-radio RNodes.
- USB radios on iOS. Push-to-talk on the web.
- Provisioning, flashing or pairing boards from the app.
- Changes to the web radio screen or **Device tests**, beyond what sharing the
  RNode code requires.

## 4. Anti-goals

- Transmitting before the operator has entered frequency, bandwidth, spreading
  factor, coding rate and power, and pressed **Connect**. There are no default
  transmit values.
- Presence or retry traffic that uses airtime at the TCP rate.
- Breaking or slowing the TCP path.
- Sending audio over radio.

## 5. Constraints

- Flutter 3.47.0; keep `pubspec.lock` consistent with it. Android minimum SDK as
  now; iOS 15 or newer.
- Radio and TCP share `PttSession` and the native bridge in `native/`.
- The app disconnects when it is hidden. Permission prompts for USB and
  Bluetooth must not drop an attempt to connect.
- Sideband and LXST source stay out of the inputs (`docs/sideband-interop.md`).
- **First test pair (user's choice):** a LilyGo T-Echo and a XIAO nRF52840
  (assumed with the Wio-SX1262, the one Reticulum-C has run), both in
  Reticulum-C's `rnode` mode. Heltec and other boards, and stock RNode
  firmware, come later and are not required to pass.
- Reticulum-C records Bluetooth working on the T-Echo, and not yet checked on
  the XIAO. If the firmware needs a fix, that is a separate change in
  Reticulum-C, raised with the user first.
- **Settings the design is for (user's):** SF8 and 500 kHz, local use. With
  CR 4/5 that is 12.5 kbit/s. The operator still enters every value.

## 6. Approaches

How the app reaches the radio:

- **A. All our own platform code.** No new dependencies, but USB-to-serial
  bridge chips (the Heltec V3 has one) need drivers we would maintain.
- **B. `usb-serial-for-android` for USB, our own Bluetooth LE code.** One
  Android dependency that handles the common USB chips. Bluetooth is small.
- **C. Flutter plugins for both.** Least code at first; depends on third-party
  upkeep and licence terms.

**Chosen by the user: B.**

## 7. Design

### 7.1 Layers

```
PttSession
  PacketTransport
    TcpTransport (HDLC)          existing
    RNodeTransport               new, wraps the existing RNode driver (KISS)
      ByteLink
        USB serial               Kotlin, usb-serial-for-android
        Bluetooth LE             Kotlin (BluetoothGatt), Swift (CoreBluetooth)
        Web Serial               existing, used only by the web radio screen
```

`lib/radio/rnode.dart`, `kiss.dart`, `byte_link.dart` and `radio_settings.dart`
are platform independent and are reused. The platform code only moves bytes,
lists devices and handles permissions, as the audio and identity channels do.

`PttSession` is given a connection to open in place of a host and port, plus
what it needs to know about it: its bitrate and whether it carries voice.

### 7.2 RNode behaviour

Taken from Reticulum-C's host interface (`src/host_posix.c`):

- **Bitrate** is `SF * (4 / CR) * bandwidth / 2^SF` bits per second, CR being the
  denominator. The node is given it in place of today's fixed 10 Mbit/s.
- **Link establishment timeout:** 6 s plus one 500 byte packet at that rate,
  plus 6 s per hop. The bitrate does not set this by itself: `ptt_bridge.c`
  passes a fixed 6000 ms when calling and gets a fixed 30 s when answering, so
  the bridge has to apply it on both sides.
- **Flow control:** send one data frame, wait for READY (`0x0f`), then send the
  next. Give up waiting after 30 s, or the air time of four full packets if
  longer. Queued packets are bounded; the oldest are dropped.
- **Airtime limits:** optional short and long term limits (`0x0b`, `0x0c`),
  in percent. Left empty, the radio's own setting stands, and the app never
  raises it by itself. Reticulum-C's `rnode` mode applies only the smaller of
  the two, as one hourly budget, and the screen says so.

**Disconnect is best effort** (author's call). READY only means the radio has
queued a frame, not sent it. The app waits for the estimated air time of what it
handed over plus 2 s, at most 10 s, showing that it is disconnecting, and then
switches the radio off. A "leaving" message can still be lost, for example at
slow settings, with many peers, or when iOS suspends a hidden app. No
background execution is added.

### 7.3 Airtime

On a radio connection (proposed values; TCP keeps today's):

| What | TCP | Radio |
|---|---|---|
| "Still here" message to each listed peer | 30 s | 5 min |
| A silent peer is dropped after | 100 s | 16 min |
| A caller asks again while waiting | 2 s | 10 s |
| A caller waits for an answer | 30 s | 90 s |

A presence message is about 250 bytes on air, roughly 0.17 s at SF8 and
500 kHz, so 1 percent of an hour covers "still here" messages to about 17
listed peers before anything else is sent. Slower settings are allowed, with a
warning that the intervals above may not fit the airtime budget; at SF10 and
125 kHz about two peers would use it up. Note that Reticulum-C's `rnode` mode caps airtime at 1 percent of each
hour unless the host sets a limit. A frame over the budget is held for up to
60 s and then dropped, after the host has already had READY.

A lost announce would otherwise leave two devices unaware of each other, so a
radio connection also offers **Announce again**, which transmits only when
pressed.

**Lost packets** (author's call). This stage adds no new recovery protocol, and
these are documented limits:

- A peer that leaves without its message arriving stays listed until it times
  out.
- A call whose request or proof is lost is retried when that peer is next heard.
  Choosing it again retries at once.
- If a link close is lost, the other side keeps the old link and ignores new
  calls until Reticulum finds the link stale, which can take minutes.
  Disconnecting and connecting on that side clears it.

### 7.4 What the user sees

- A connection choice above the connection fields, disabled while connected.
- **Server:** host and port, as now.
- **USB radio:** the attached device to use, then radio settings.
- **Bluetooth radio:** the RNode to use, then radio settings.
  - Android lists devices already paired in system settings.
  - iOS has no such list for these devices, so the app scans for the Nordic
    UART service and the system asks for the PIN when connecting.
- The connect button reads **Connect to radio** and **Disconnect from radio**.
- The last connection type, host, port, device and radio settings are
  remembered and filled in. Nothing connects by itself.
- Failures say what happened: no device, permission refused, not paired, no
  RNode answered, firmware too old, a setting the radio refused, radio lost.

### 7.5 Bluetooth LE details

Nordic UART service `6e400001-b5a3-f393-e0a9-e50e24dcca9e`; write to
`...0002`, notifications from `...0003`. Writes are split to the negotiated MTU
less three bytes. The link must be paired (encrypted).

### 7.6 Order of work

Each stage is usable and tested on hardware before the next.

1. Connection choice, `RNodeTransport`, bitrate and timing in the session, and
   USB on Android.
2. Bluetooth LE on Android.
3. Bluetooth LE on iOS. iOS code is built and tested on the user's Mac.
   Push-to-talk over TCP is confirmed on the iPhone first, so that older iOS
   faults are not mistaken for Bluetooth faults.

### 7.7 Testing

- Unit tests with a fake `ByteLink`: transport framing, flow control and its
  timeout, ordering on disconnect, bitrate, radio timing and disabled talk.
- Native smoke test for the node with a low bitrate.
- Widget tests for the connection choice.
- Bench tests as in section 2. A phone whose USB port holds a radio needs `adb`
  over Wi-Fi.
- The README states what has and has not been tried on hardware.

## 8. Left to the builder

- Channel names and file layout; how the connection is described to the session.
- How the bitrate reaches the native node.
- Device filtering, serial line settings (115200 baud, DTR and RTS per chip),
  Bluetooth write pacing.
- Wording not given above.
