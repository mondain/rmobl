# Voice over radio: design

Status: approved 2026-11-30, then corrected the same day: the first channel
figures left out the radio's wait for a clear channel, so Opus does not fit at
SF8 and 500 kHz. Sections 2, 5, 7.1 to 7.4, 7.6 and 7.7 carry the correction.

This replaces one non-goal and one anti-goal of the
[RNode connections design](2026-11-30-rnode-connections-design.md): "voice over
radio" and "sending audio over radio". Everything else there stands.

## 1. Intent

Push-to-talk over a radio finds and links peers but carries no voice. Make
**Hold to talk** work over an RNode, with speech heard while the other person is
still talking, at a codec rate that fits what the radio can carry.

## 2. Goals

- Hold to talk over a radio link, half-duplex, with the same acceptance rules as
  today: no audio is sent or played until a caller is accepted.
- The codec and rate follow the bandwidth available, without the operator
  choosing a codec: Opus where it fits, Codec2 where only a very low rate does.
- Where nothing fits, the app says voice is not available at these settings.
- Voice through a server stays as it is.

Done means a bench test between two phones with their own radios: speech is
understood in both directions at SF8 and 500 kHz (Codec2 3200), and at one
setting fast enough for Opus (SF6, 500 kHz).

## 3. Non-goals

- Adapting to measured loss, signal or channel use.
- A manual codec or rate control.
- Recording a message and sending it afterwards.
- Retransmitting lost audio.
- Voice through relays, between radio and server, or on the web.
- Bluetooth radios on iOS (stage 3 of the connections design, separate).

## 4. Anti-goals

- Raising an airtime limit, or any radio setting, by itself.
- Transmitting audio except while **Hold to talk** is held (plus what is still
  waiting to be sent from that press).
- Delay that keeps growing during a long press.
- Changing the audio format used through a server, which older installs speak.

## 5. Constraints

- A LoRa channel is half-duplex and slow. At SF8, 500 kHz, CR 4/5 it is
  12.5 kbit/s. Today's voice, one 16 kbit/s Opus frame per link packet, needs
  about 45 kbit/s.
- A link packet carries at most 396 bytes of audio (`RMOBL_PTT_PAYLOAD_CAPACITY`
  400, less the header).
- The firmware waits for a clear channel before every packet: 48 ms plus 0 to
  336 ms at rates up to 30 kbit/s (about 216 ms on average), 12 ms plus 0 to
  84 ms above.
- Reticulum-C's `rnode` mode allows 1% of each hour unless the host sets a limit.
  A frame over the budget is held up to 60 s, then dropped, after READY.
- Codec2 is LGPL 2.1; RMobl is MIT.
- Flutter 3.47.0, `pubspec.lock` unchanged. Android as now.

## 6. Approaches

- **A. Near-live, bundled frames.** Several 20 ms frames go in one link packet,
  played as they arrive. Feels like push-to-talk. Does not reach the slowest
  settings.
- **B. Record, then send.** Better quality, slower settings, but the wait grows
  with the message.
- **C. Codec2 only.** Reaches slower settings, but sounds robotic even where the
  channel could carry Opus.

**Chosen by the user:** A, with the Opus rate variable with the bandwidth
available, and Codec2 added as an option for very low bandwidth.

## 7. Design

### 7.1 Choosing the mode

"Bandwidth available" is taken from the entered settings (author's call). The
app works out how long the radio needs for one packet, the average wait for the
channel plus the air time, as the firmware computes them. It takes the first
mode in order of quality that fits in at most 70% of the channel with a bundle
no longer than 1.5 s, using the shortest such bundle:

Opus 8 kbit/s, Opus 6 kbit/s, Codec2 3200, 2400, 1600, 1200, 700C.

So, for example (calculated, not measured):

| Settings | Voice mode | Bundle, about |
| --- | --- | --- |
| SF6, 500 kHz | Opus | under 0.5 s |
| SF8, 500 kHz | Codec2 3200 | 0.8 s |
| SF7, 125 kHz | Codec2 1600 | 1.1 s |
| SF8, 125 kHz | Codec2 700C | 1.2 s |
| SF9, 125 kHz and slower | none | |

Speech is heard about a bundle plus its air time late. Opus uses a constant bit
rate, narrowband, so frames have one size. Codec2 works at 8 kHz, so the app
converts to and from its 16 kHz audio. The screen shows the mode in use beside
**Hold to talk**.

### 7.2 On the link

- A new payload type carries a bundle: the mode, a number for the press, a
  sequence number, then the frames. The receiver decodes by the mode in the
  packet, not by its own settings.
- The server connection keeps today's one-frame payload.
- Releasing the button sends the part-filled bundle, then the end marker.
- An install without this feature ignores the new type and hears nothing.

### 7.3 Playing and losing

- Each bundle is played as it arrives. A missing sequence number is played as
  silence of that length, so speech keeps its timing.
- A bundle from a press that has already ended is dropped, so audio the radio
  held back is not played much later.
- Receiving stops at the end marker, which ends that press, or after silence of
  two bundle lengths plus one second, which does not: later bundles of the same
  press are played (author's call).
- While receiving, **Hold to talk** is disabled, as now. If both press at once,
  neither hears the other.

### 7.4 Keeping up

The radio says READY when it has room to queue another packet, not when it has
sent it. If it stops taking packets, at most two wait in the app and further
audio is dropped; the sender is told "The radio cannot keep up" (author's call).
Audio that the radio itself holds back, as under an airtime limit, can arrive up
to 60 s late and is then played unless a newer press or the end marker came
first. The app cannot see that.

Found in review: the radio queues up to 64 packets or 6144 bytes, so when the
channel gives less than calculated, delay grows to about 11 s at SF8 and 500 kHz
(over 30 s at the slowest settings) before READY is withheld. This falls short
of the anti-goal on delay in section 4. Bounding it needs the radio to report
what it has actually sent, which is not done.

### 7.5 Airtime

Talking uses most of the channel while the button is held. With no limit
entered, the radio's own applies; on Reticulum-C's `rnode` mode that is under a
minute of talking in an hour. The app says so beside **Hold to talk** when no
limit is entered, and changes nothing by itself. The operator remains
responsible for what they are allowed to transmit.

### 7.6 Codec2

- Codec2 1.2.0, pinned and fetched by the native CMake build like the other
  dependencies.
- Android: its own shared library, which can be replaced.
- iOS: not built yet (author's call): iOS has no radio connection, and voice
  through a server does not use Codec2. How to meet the LGPL for App Store
  distribution is to be decided with iOS Bluetooth.
- Its licence is listed under **About RMobl**. The web build does not include it.

### 7.7 Order of work

1. Codec profiles and Codec2 in the native build.
2. Mode choice, bundles, the session and the screen.
3. Bench test on Android.

### 7.8 Testing

- Unit tests for the mode choice, bundle format, gaps, late bundles, the
  waiting limit, and that nothing is sent without a press or acceptance.
- Native smoke tests for each codec mode, round trip.
- Bench: at SF8/500 kHz and an Opus setting, speech understood both ways, delay
  noted, and the channel keeps up for a 30 s press. Needs the user's
  go-ahead before transmitting.
- The README states what has and has not been tried.

## 8. Left to the builder

File layout, the bundle's exact bytes, where resampling lives, Codec2 build
details including its code generator in cross builds, and wording not given
above.
