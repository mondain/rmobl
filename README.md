# RMobl

A voice app for [Reticulum](https://github.com/markqvist/Reticulum), built
with [Flutter](https://github.com/flutter/flutter). It has live push-to-talk
and two-way calls between RMobl installs through a Reticulum node on TCP, both
tried between Android and iOS devices. A [Linux desktop build](#linux) can
stand in as one end when testing.

It is early software. It exchanges text messages with Sideband, but does not yet
talk or call with Sideband or LXST.

On Android, iOS and Linux it can also talk to another RMobl install
[over an RNode radio](#over-an-rnode-radio). Voice over radio is new and has had
only short indoor tests.

## What works

| Feature | Android | Web | iOS | Linux |
| --- | --- | --- | --- | --- |
| Push-to-talk with live audio | Yes | Simulated | Yes | Tried briefly |
| Two-way calls through a server | Tried briefly | Simulated | Tried briefly | Tried briefly |
| Text messages | Tried briefly | No | Not yet built | Built, not yet tried |
| Contacts and appearance | Yes | Yes | Yes | Built, not yet tried |
| Saved identity, import and export | Yes | No | Built, not yet tried | Built, not yet tried |
| Push-to-talk connection over a Bluetooth RNode | Tried briefly | No | Tried briefly | Tried briefly |
| Push-to-talk connection over a USB RNode | Built, not yet tried | No | No | Tried briefly |
| Voice over an RNode | Tried briefly | No | Tried briefly | Tried briefly |
| Announces through a USB radio (**Radio** screen) | No | Chrome and Edge | No | No |
| Device tests (audio, TCP announces) | Yes | No | Built, not yet tried | Yes |

Push-to-talk has been tried by hand between Android and iOS devices through a
Reticulum node reached over Wi-Fi, and between a Pixel 10 Pro XL and a Pixel 4
XL, with the node on a computer reached over USB. Nothing marked "Built, not yet
tried" has been.

Calls have been tried by hand between an iPhone and a moto g power (2026), with
audio heard in both directions. With version 0.4.0, a call of about three
minutes between a Pixel 10 Pro XL and the moto connected, carried data both ways
and hung up cleanly on both; nobody listened to its audio.

Text messages have been tried between a Pixel 10 Pro XL and Sideband on the
same phone, and between that phone and RMobl's messaging code run on a Linux
computer, through a node on the computer. The Linux app's message screens have
not been tried by hand, iOS has not been built with messages, and no message
has been sent over a radio.

Calls between the Linux build and a phone have also been tried by hand, and
worked by ear. So did push-to-talk from the Linux build over a USB radio;
through a server, and over a Bluetooth radio, its push-to-talk has not been
tried by ear.

The same two phones then called each other through a public server across the
internet, both on Wi-Fi, and used push-to-talk through it, with speech fine in
both directions by ear. Mobile data and two different servers have not been
tried. See [testing through a public server](docs/public-server-testing.md).

The web app at <https://mondain.github.io/rmobl/> is built from the latest
published release. Releases up to v0.1.0 predate push-to-talk, the radio and
the device tests, calls arrived in v0.4.0, the Linux build in v0.5.0 and text
messages in v0.8.0. The
[privacy policy](https://mondain.github.io/rmobl/privacy.html) is published with
the web app. Releases from v0.6.0 include a [Linux package](#linux). Releases
do not include Android or iOS packages, so build those from source.

- [Push-to-talk](#push-to-talk)
- [Over an RNode radio](#over-an-rnode-radio)
- [Identity](#identity)
- [Contacts and other features](#contacts-and-other-features)
- [Web radio](#web-radio)
- [Building and testing](#building-and-testing)
- [Branding and store artwork](#branding-and-store-artwork)
- [Releases](#releases)

## Push-to-talk

Two phones running RMobl can talk, half-duplex. They need Android 7 or newer,
or iOS 15 or newer; a Linux computer can be either of the two. They reach each other through a Reticulum node, as described
here. Android can instead use [an RNode radio](#over-an-rnode-radio).

### Set up a node

Both devices need to reach a Reticulum node with transport enabled and a
`TCPServerInterface` without interface access codes. That can be `rnsd`, from
[Reticulum](https://github.com/markqvist/Reticulum), or `reticulum-c-node`, from
[Reticulum-C](https://github.com/mondain/reticulum-c), which RMobl is built on.
Both take this configuration. Put it on a computer, using that computer's
address:

```ini
[reticulum]
  enable_transport = yes

[interfaces]
  [[RMobl server]]
    type = TCPServerInterface
    enabled = yes
    listen_ip = 192.168.1.10
    listen_port = 4242
    # Otherwise a device that reconnects often becomes unreachable for a while.
    announce_rate_target = 1
```

Then start `rnsd`, or build and start `reticulum-c-node`, which needs CMake, a C
compiler and the OpenSSL development files. For it, save the configuration to a
file of its own:

```sh
git clone --branch v0.10.0 https://github.com/mondain/reticulum-c
cmake -S reticulum-c -B reticulum-c/build
cmake --build reticulum-c/build --target reticulum-c-node
mkdir -p -m 700 node-private
reticulum-c/build/reticulum-c-node --config node.conf \
  --identity node-private/identity --admin node-private/admin.sock
```

Anyone who can reach that address and port can use the node.

To test Android phones without opening a port to your network, set
`listen_ip = 127.0.0.1`, connect each phone over USB, run this for each, and
enter `127.0.0.1` as the host:

```sh
adb -s <device-id> reverse tcp:4242 tcp:4242
```

An Android emulator reaches the computer's `127.0.0.1` at `10.0.2.2`.

### Network stamps

Reticulum 1.6.2 nodes, and `reticulum-c-node` from 0.10.0, pass on only
announces and path requests that carry a network stamp, a small proof of work.
RMobl stamps both. The announce stamp takes some seconds to find, longer on an
older phone, and depends only on the device's identity. It is found once, when
you first connect, and saved. Meanwhile the screen says it is preparing to be
discoverable, and other devices may not list this one yet. Importing another
identity means finding its stamp.

A device running RMobl 0.3.0 or older does not stamp, so such a node does not
list it. `reticulum-c-node` can accept it with this in its configuration;
`rnsd` 1.6.2 has no working equivalent:

```ini
[stamps]
enforce_stamps = No
```

### Talk

1. On each device, select **Push to talk**, enter the host and port, and
   select **Connect to server**.
2. On one device, tap the other in the list, type its destination, or choose
   it with the contacts button at the end of the destination box.
3. The other device shows the caller with **Accept**, **Decline** and
   **Always accept**. Once accepted, both show **Ready to talk**.
4. Hold **Hold to talk** while speaking. The phone asks for the microphone the
   first time; hold again after allowing it.

**Disconnect from peer** ends the call and leaves you connected to the server.
To talk again, choose the other device again.

The microphone runs only while the button is held. Playback uses the media
volume. While one side talks, the other cannot.

### Call

1. On each device, select **Call**, enter the host and port, and select
   **Connect to server**.
2. On one device, choose or type the other's destination and select **Start
   call**.
3. The other device rings, in either mode, with **Answer** and **Decline**.
   The caller hears it ringing and can **Cancel**.
4. Once answered, both talk at once. A call starts on the earpiece;
   **Speaker** switches to the loudspeaker, **Mute** stops your microphone,
   and **Hang up** ends it for both.

A call always rings, even from a contact set to be accepted automatically. It
ends if unanswered for 30 seconds, or after 10 seconds with nothing from the
other side. The phone rings only while RMobl is open, and leaving the app ends
the call. Calls need a server connection; a radio cannot carry them. Not in
this version: calls while the app is in the background or the screen is
locked, the phone's own call screen, video, group calls, call history and
Sideband.

### Messages

On Android, iOS and Linux, RMobl sends text messages while both ends are
connected. By default they use LXMF, so they can be exchanged with another RMobl
or with [Sideband](https://github.com/markqvist/Sideband). RMobl's own smaller
format, [rmobl.pm](#the-rmoblpm-format), can be chosen instead.

- **Message** on a contact opens the conversation. RMobl fills in an RMobl
  contact's messaging address once it has heard them. For a Sideband user,
  enter the LXMF address Sideband shows; such a contact needs no Reticulum
  destination.
- **Messages** in the app bar lists conversations and shows your own messaging
  address. Those from addresses not in your contacts are listed apart, to save
  or delete.
- A message shows **Delivered** once the other app confirms it, and **Not
  delivered** if no confirmation comes. Nothing is stored for later: there is
  no propagation node support.
- **Message format**, on the Messages screen, chooses what you send in. Both
  formats are always received, into one conversation. rmobl.pm reaches only
  RMobl: to anyone else the message is not delivered, and RMobl does not switch
  to LXMF on its own.
- **Sender not verified** marks a message whose signature could not be checked
  because the sender's key had not been learned.
- Text only, up to 4096 characters. Sideband's icons and telemetry are ignored,
  and there are no attachments, groups or notifications.
- History is stored unencrypted on the device, the latest 500 messages of each
  conversation.

If RMobl uses an identity imported from Sideband, both apps have the same
messaging address, and a message can reach either one.

Messages from RMobl carry no ratchet, so one short enough to travel in a single
packet lacks forward secrecy.

#### The rmobl.pm format

Each instance has a second destination, `rmobl.pm`, for the same identity as its
`lxmf.delivery` messaging address, and announces both. A sender is always named
by their messaging address.

A message body is:

| Bytes | Content |
| --- | --- |
| 1 | `0x10` if the text is plain, `0x11` if it is compressed |
| 4 | A number, big endian, the same at every try of one message |
| rest | The text in UTF-8, or its compression |

Compression is raw deflate with a preset dictionary of common phrases, used only
when the result is smaller. The dictionary is in
[`lib/messaging/deflate.dart`](lib/messaging/deflate.dart) and is part of the
format.

A short message is one packet to the recipient's `rmobl.pm` destination, holding
the sender's messaging address (16 bytes), their Ed25519 signature (64 bytes)
and the body. The signature covers the recipient's `rmobl.pm` destination, the
sender's address and the body. A longer message goes over a link: the sender
identifies on it and sends the body alone, as a resource.

Over a short message this saves about ten bytes of overhead against LXMF, plus
what compression takes off the text; over a link the overhead is five bytes.

### Who can be heard

No audio is sent or played until a caller is accepted. A request that is not
answered in 30 seconds is dropped. Choosing a destination yourself, including
from your contacts, accepts it in advance, so it can call you back without
asking. Accepted and declined callers are remembered until you disconnect.

When a link or a call is accepted, on either side, you are offered to save a
peer you have not saved as a contact; the call goes ahead while you type, and
**Cancel** skips it.

**Always accept** saves the caller as a contact whose calls are accepted
without asking. The **Accept calls automatically** switch on a contact turns
this on or off. While you are connected, such a contact can start playing
audio on your device at any time. Before saving one, check the destination
with the person you expect, over a channel you trust.

### Who is there

A device announces itself when it connects. After that, devices that list each
other exchange small messages, encrypted to the recipient and signed by the
sender: one every 30 seconds to say it is still there, and one on
disconnecting. A device that disconnects or leaves the app is removed from the others' lists, any link to it ends, and they show that
it disconnected. One that goes silent, for example because it lost the network
or the app was killed, is removed after about 100 seconds.
A device that comes back is not called again by itself; choose it to call it.
When you connect with a peer you chose still in the destination box, it is
called as soon as it is heard.

### Limits

- **Reconnecting often.** Transport nodes limit how often a destination may
  announce, by default to about once an hour after a few extra announces.
  RMobl announces each time it connects, so a device that has connected more
  than a few times within an hour can become unreachable through a default
  node until the limit passes: it is not listed, and calling it does not
  work. The `announce_rate_target` line above avoids this on a node you
  control.
- **One link at a time.** A device with a link ignores other callers, so
  anyone who can reach the node can keep it busy for a while.
- **No background use.** Leaving the app disconnects. On Android and iOS the screen stays on while RMobl is in front,
  so that an idle screen does not end the connection.
- **RMobl only.** Audio is Opus at 16 kb/s in an encrypted Reticulum link,
  with RMobl's own signaling under the destination name `rmobl.ptt`. See the
  [Sideband interoperability notes](docs/sideband-interop.md).

## Over an RNode radio

On Android and Linux, push-to-talk can use an RNode LoRa radio, on USB or
Bluetooth LE, in place of a server. On iOS it can use one over Bluetooth LE
only. It finds and links peers, and carries voice where the radio settings
allow.

**Voice over radio has had one short indoor test**, by ear, with the phones,
radios and settings of the Bluetooth test below, which used Codec2 3200. Short
counts were understood in both directions. Presses from the Pixel of up to about
27 seconds, with a 50% airtime limit entered, sounded fine, with a delay that was
not troublesome. One early press from the moto may have lost its first two words;
later presses did not. The delay was not measured. Long presses from the moto,
Opus, other settings, range and a busy channel have not been tried.

**iOS** has had one short bench test, an iPhone with a Bluetooth RNode against an
Android phone with another: the PIN was accepted, the phones linked, and speech
was heard in both directions. Not tried on iOS: a wrong PIN, **Disconnect** while
connecting or at the PIN prompt, a radio switched off while connected, reconnecting
without a PIN prompt, range, and Opus.

**Bluetooth on Android** has had one short test: a Pixel 10 Pro XL with a LilyGo T-Echo and
a moto g power (2026) with a XIAO nRF52840 Wio-SX1262, both boards in
Reticulum-C's `rnode` mode, at 915 MHz, 500 kHz, spreading factor 8, coding rate
4/5 and 1 dBm. The phones listed and linked each other, each noticed the other
disconnecting, linked again after reconnecting, and a connection cancelled while
it was being made did not stop the next one. A new caller was accepted from the
prompt. Not tried: range, a long session, a radio switched off or out of reach,
and a peer that vanishes without saying so. **USB** on Android has only been
tested in software.

**Linux, USB** has had one short bench test: a Heltec on USB, against a moto g
power (2026) with a Bluetooth RNode, at the settings above. The two listed and
linked each other, and a 6 second press from each side was received and played by
the other. Push-to-talk over radio was then tried by hand from the Linux window,
and speech was heard clearly in both directions. A LilyGo T-Echo on USB was
opened and configured, with no peer.

**Linux, Bluetooth** has had one short bench test: the Linux app on an RNode
over Bluetooth, against a second session in the same
program on a Heltec on USB, at the settings above. They listed and linked each
other, and a 6 second tone each way was received and played. Speech over it has
not been tried by ear.

Each phone or computer needs its own radio, in range of the other's. A stock RNode needs
firmware 1.52 or newer. A board running
[Reticulum-C](https://github.com/mondain/reticulum-c) must be set to
`mode rnode`.

1. Select **Push to talk**, then how the radio is reached:
   - **USB radio:** attach it first.
   - **Bluetooth radio:** on Android and Linux, pair it first, in the system's
     Bluetooth settings. On iOS, nothing is paired first: iOS asks for the PIN when
     RMobl connects the first time, and asks for Bluetooth permission only once
     you choose this.
     Reticulum-C boards advertise only once a PIN is set
     (`set ble.pin 123456`, with your own six digits), for example in the
     [Reticulum-C setup page](https://mondain.github.io/reticulum-c/)'s console
     over USB. Close other apps that use the radio, such as Sideband: Android
     lets two apps share one Bluetooth link, and RMobl cannot tell that another
     is driving the radio.
2. Choose the device, and allow access when Android or iOS asks (for Bluetooth, the
   nearby devices permission, on Android 12 or newer). **Refresh** looks
   again. On Android and Linux only paired devices whose name starts with
   "RNode" are listed for Bluetooth; on iOS, RNodes found by a three second scan are, so a
   radio switched on later needs **Refresh**.
3. Enter the frequency, bandwidth, spreading factor, coding rate and transmit
   power, the same on both radios. There are no defaults, so use only values you
   are allowed to transmit with where you are. The airtime limits are optional,
   and the app never raises a limit by itself.
4. Select **Connect to radio**. Connecting transmits: it announces this device.
5. Call and accept as with a server. Both show **Linked**.

The settings are remembered and filled in next time, but nothing connects by
itself.

### Talking over radio

A radio carries far less than a network, so speech is coded much harder and sent
several 20 or 40 ms frames to a packet. The app picks the mode from the settings
you enter: the best one that takes at most 70% of the channel, counting the time
the radio waits for a clear channel before each packet. The screen shows the
mode and about how far behind speech is heard. For example, calculated rather
than measured:

| Settings | Voice | Behind, about |
| --- | --- | --- |
| SF6, 500 kHz | Opus 8 kbit/s | 0.4 s |
| SF8, 500 kHz | Codec2 3200 | 1.3 s |
| SF7, 125 kHz | Codec2 1600 | 1.8 s |
| SF9, 125 kHz and slower | none | |

Codec2 at these rates sounds synthetic. Opus needs a fast setting, which
reaches less far.

- Hold to talk works as with a server, one side at a time. If both press at
  once, neither hears the other.
- A lost packet is a gap; nothing is sent again.
- **Talking uses most of the channel.** With no airtime limit entered,
  Reticulum-C's `rnode` mode allows under a minute of talking in an hour. The
  app never raises a limit by itself. Audio held back by the limit can arrive up
  to a minute late, or not at all, and the sender is not told.
- **Delay can grow on a busy channel.** The radio takes packets into its own
  queue before sending them, and the app cannot see how many wait there. If the
  channel gives less than calculated, because of other stations, interference
  or an airtime limit, speech arrives later and later during a long press:
  about 11 seconds behind at SF8 and 500 kHz, and over half a minute at the
  slowest settings, before the queue is full. Only then is audio dropped and the
  app says the radio cannot keep up. These figures are calculated, not
  measured. Short presses limit the delay.
- Both phones need a version with radio voice. An older one hears nothing.

Air time is scarce, so radio timing is slower than with a server:

| | Server | Radio |
| --- | --- | --- |
| "Still here" message to each listed peer | 30 s | 5 min |
| A silent peer is removed after | about 100 s | 16 min |
| A caller waits for an answer | 30 s | 90 s |

- A lost announce can leave two devices unaware of each other. **Announce
  again** sends another.
- Reticulum-C's `rnode` mode allows transmission for 1% of each hour unless a
  limit is given, and applies only the smaller of the two limits, over an hour.
  A packet over the limit is held for up to a minute, then dropped without the
  app knowing. At spreading factor 8 and 500 kHz, 1% covers "still here"
  messages to about 17 peers; slow settings cover very few, and the app warns
  below 5 kbit/s.
- Disconnecting waits up to 10 seconds for the radio to send, then turns it
  off, so the other side may not hear that you left.
- A lost packet is not recovered by anything new: a call may need choosing the
  peer again, and if a hang-up is lost the other side can ignore calls for some
  minutes, until it disconnects and connects.
- Both phones must hear each other directly. Reaching peers through a relay, or
  from a radio to a server, has not been tried.
- **Disconnect** pressed while a Bluetooth connection is still being made ends
  the attempt at once on iOS, where this was tried: giving up and connecting
  again three times in a row worked, by an on-device test. On Android it is
  built the same way but has not been tried, and the next connection may still
  take up to 20 seconds longer.
- Not every failure is explained. Turning
  Bluetooth off while connected, for example, only says that the radio was
  disconnected.

The Android app uses
[usb-serial-for-android](https://github.com/mik3y/usb-serial-for-android) for
the USB serial chips, which Gradle fetches from JitPack.

## Identity

Each phone creates a push-to-talk identity the first time it needs one and
keeps it, so its destination stays the same. A stable destination also lets
others on the network recognize your device. The private key does not move to
another phone with a backup:

- On Android it is encrypted with a key in the Android Keystore and left out
  of backups. Uninstalling the app or clearing its data loses it.
- On iOS it is kept in the Keychain for this device only, readable while the
  phone is unlocked. Keychain items can outlive the app, so do not count on
  uninstalling to remove it.
- On Linux it is in `~/.local/share/org.gregoire.rmobl/ptt_identity`, readable
  only by your user. It is not encrypted.

Anyone with the private key can impersonate you and read what is sent to you.

**Export identity**, available while disconnected, shows the key as Base32
text, the form Sideband and `rnid -B` use, and can copy it. On iOS the copy
stays on the device and expires after two minutes.

**Import identity** replaces this device's identity with:

- a pasted key in Base32, or in the hex or Base64 forms of `rnid`; or
- the one in a file you choose: a Sideband backup
  (`sideband_backup_*.tar.gz`), a Reticulum identity file, or a text file
  holding a key.

Only `primary_identity` is read from a Sideband backup. The backup also holds
your messages, so delete it when you no longer need it. The reader follows the
layout of a Sideband 2.3.0 backup.

Before you replace the identity, the dialog shows the **Sideband address**
(the LXMF delivery destination) of the key. Check that it matches what
Sideband shows. An imported Sideband identity is the same Reticulum identity,
but RMobl's push-to-talk destination differs from your Sideband address,
because the two are derived from different names. Moving an identity from
RMobl to Sideband has not been tried.

## Contacts and other features

**Contacts** saves names and Reticulum destinations on the device, or in the
browser's local storage on the web. Tap a contact to use its address, or use
the button at the end of the destination box. The box shows the contact's name
when the destination belongs to one. Use a contact's menu to edit or delete
it. On Android, iOS and Linux a contact can also hold a messaging address;
see [Messages](#messages).

**Appearance** chooses System, Light, or Dark. **About RMobl** shows the
version, the open-source licenses, and on Android, iOS and Linux whether the
native libraries work on the device.

**Call** and **Push to talk** on the web are demonstrations: they use no
microphone, playback, or network.

### Device tests

**Device tests** in the app bar checks the audio and network paths separately
from push-to-talk. It is unavailable while push-to-talk is connected.

**Audio loopback** records up to 10 seconds at 16 kHz mono in 20 ms frames,
encodes each frame with Opus, and plays the result after you select **Stop and
play**. Nothing is stored or sent.

**Reticulum over TCP** connects to a `TCPServerInterface` without access
codes. **Send announce** announces this device's `rmobl.node` destination,
and valid announces from others are listed. Nothing is sent until you ask.
This identity is separate from the push-to-talk one and changes when the app
restarts.

## Web radio

In browsers with Web Serial, such as desktop Chrome and Edge, the **Radio**
button connects to an RNode on USB (firmware 1.52 or newer). The page must be
served over HTTPS or from localhost.

Enter the frequency, bandwidth, spreading factor, coding rate, and transmit
power. There are no defaults, so use only values you are allowed to transmit
with where you are, and observe any duty cycle limit. **Connect** turns the
radio on to receive. Nothing is transmitted until you select **Send
announce**. Announces with a valid signature are listed with their destination
and signal figures. Leaving the screen turns the radio off.

Each session uses a new identity and the destination name `rmobl.node`. The
radio exchanges announces only: no links, messages, or voice. Common LoRa
settings carry less than the Opus profiles need.

## Building and testing

Use [Flutter](https://github.com/flutter/flutter) 3.47.0 with
[Dart](https://github.com/dart-lang/sdk) 3.13, the version CI uses. Another
Flutter version can rewrite `pubspec.lock` so that CI fails, so do not commit
lock file changes unless you changed a dependency.

### Linux

A desktop build for testing against phones, built and tried on x86-64 Ubuntu
24.04. It has push-to-talk and calls through a server, and push-to-talk over an
[RNode radio](#over-an-rnode-radio) on USB or Bluetooth LE.

Releases from v0.6.0 attach it as `rmobl-linux-x64-<version>.tar.gz`, so
nothing has to be built: extract it and follow its `README.txt`. It needs glibc
2.38 or newer, as on Ubuntu 24.04.

What to know about the package:

- **x86-64 only.** There is no ARM build, so it does not run on a Raspberry Pi.
- **Ubuntu 22.04 and older cannot run it**, nor can other systems with an older
  glibc. Building from source on such a system has not been tried.
- It needs GTK 3, OpenGL ES and PulseAudio or PipeWire. Desktop installs
  usually have them; on a bare Ubuntu 24.04:
  `sudo apt install libgtk-3-0t64 libpulse0 libegl1 libgles2`.
- It is an archive, not an installer: it adds no menu entry and does not update
  itself.
- It includes Codec2, which is under the LGPL 2.1, as a separate library,
  `lib/librmobl_codec2.so`, that can be replaced. The license is included, and
  the release carries its source as `codec2-1.2.0-source.tar.gz`.

To build it yourself:

```sh
sudo apt install clang cmake ninja-build pkg-config git libgtk-3-dev libpulse-dev meson
flutter build linux
build/linux/x64/release/bundle/rmobl
```

[Building and installing on Linux](docs/linux-install.md) covers installing it
for your own user, adding a menu entry and importing an identity.

`flutter run -d linux` runs a debug build. Audio goes to the system's default
microphone and speaker through PulseAudio, or PipeWire standing in for it.

- **Bluetooth radios** go through BlueZ, Linux's Bluetooth service. Pair the
  radio first, in the desktop's Bluetooth settings or with `bluetoothctl`.
- **USB radios** need your user to be in the `dialout` group. Every USB serial
  port is listed, whether or not it is a radio, so choose the right one.
- **Echo cancellation in calls** is WebRTC's AEC3, from
  [webrtc-audio-processing](https://freedesktop.org/software/pulseaudio/webrtc-audio-processing/)
  2.1, which the build downloads, checks and builds with meson, along with the
  Abseil library it needs. It is on from the start of a call to its end; not
  in push-to-talk, and without noise suppression. It has been tried only with
  test sound, not in a call by ear, so use headphones if the other side hears
  itself.
- **Speaker** on the call screen does nothing: choose the output in the system's
  sound settings.
- Losing focus stops push-to-talk, and minimizing the window disconnects.
- Two copies on one computer need different identities. Start the second with
  `XDG_DATA_HOME=/some/other/directory`.

`tool/test_linux_audio.sh` tests the echo canceller with synthetic audio, and
the audio code against a temporary silent device; it needs `pactl`. The [device tests](#device-tests) under
`integration_test/` run with `flutter test <file> -d linux`, one file at a time.
They use the real microphone, speaker and saved identity unless you set
`PULSE_SINK`, `PULSE_SOURCE` and `XDG_DATA_HOME`.

### Android

Set up the Android SDK and a JDK, then, with a device or emulator connected:

```sh
flutter pub get
flutter run
```

Android builds compile the native libraries. They need Git, and CMake 3.22.1
and the NDK from the Android SDK, which Gradle can install. The first build
downloads the Reticulum-C, libopus and Codec2 sources, and building Codec2 also
needs a C compiler for your own computer.

```sh
flutter build apk --debug
```

Release builds are signed with the debug key unless `android/key.properties`
names an upload key; see the
[Google Play notes](store/google-play/README.md).

### Web

```sh
tool/build_web_native.sh
flutter run -d chrome --wasm
flutter build web --wasm --no-web-resources-cdn
```

The first command compiles Reticulum-C into `web/native/` and needs
[Emscripten](https://github.com/emscripten-core/emscripten), CMake, Git, and
Node. Without it the app still runs, but the radio cannot connect.

Serve all of `build/web/` over HTTP or HTTPS, with `.wasm` responses served as
`application/wasm`. For deployment under a subpath, pass
`--base-href /your-path/` when building. Flutter includes a JavaScript
fallback for browsers that cannot run the Wasm build. See the
[Flutter WebAssembly deployment guide](https://docs.flutter.dev/platform-integration/web/wasm).

### iOS

On macOS with Xcode and CMake, build the native libraries first. The app does
not link without them:

```sh
tool/build_ios_native.sh
```

It builds ARM64 static libraries for devices and for the simulator on Apple
silicon, and writes them to `ios/native/`, which is not committed. Run it again
after changing anything in `native/`. Then:

```sh
flutter build ios --simulator
```

To install on an iPhone, enable Developer Mode on it (Settings > Privacy &
Security), connect it, trust the computer, then run:

```sh
flutter run --release -d <device-id>
```

The Xcode project signs with the development team `HQRAH8M36X`. Change
`DEVELOPMENT_TEAM` in Xcode (Runner > Signing & Capabilities) to use your own.
With a free personal team the app expires after seven days.

The iOS code for audio, the saved identity and the Bluetooth radio is in
`ios/Runner/VoiceAudio.swift`, `ios/Runner/IdentityStore.swift` and
`ios/Runner/BleSerial.swift`.

### Tests

```sh
flutter analyze
flutter test
flutter test integration_test -d <device-id>
```

The last command runs on an Android device or emulator. It uninstalls the app
afterwards, which deletes its identity and contacts, so do not point it at a
phone whose data you want to keep.

The audio tests are skipped unless the microphone permission is granted. To
run them, install a debug build with its permissions granted first:

```sh
flutter build apk --debug
adb -s <device-id> install -r -g build/app/outputs/flutter-apk/app-debug.apk
flutter test integration_test/audio_test.dart -d <device-id>
```

### Native code

The CMake project in `native/` pins
[Reticulum-C](https://github.com/mondain/reticulum-c) v0.10.0,
[libopus](https://github.com/xiph/opus) 1.6.1 and
[Codec2](https://github.com/drowe67/codec2) 1.2.0. It builds three libraries:

- `rmobl_reticulum`: announces and their network stamps, TCP framing, and
  push-to-talk links and messages
- `rmobl_opus`: the voice codec, with 20 ms mono frames at 16 kb/s wideband,
  a 12 kb/s narrowband profile, and 8 and 6 kb/s constant rate profiles for
  radio voice
- `rmobl_codec2`: Codec2 3200, 2400, 1600, 1200 and 700C, for slower radio
  settings

The Android app packages all three for ARM64, 32-bit ARM, and x86-64, and the
iOS app links all three statically, Codec2 as its own archive so that only the
parts the app calls are included. Codec2 is licensed under the LGPL 2.1 and is
its own library.
The web module contains the announce code only.

To build and test on the host, with Git, a C compiler, and
[CMake](https://github.com/Kitware/CMake) 3.22 or newer:

```sh
cmake -S native -B build/native -DCMAKE_BUILD_TYPE=Debug
cmake --build build/native
ctest --test-dir build/native --output-on-failure
```

CMake normally fetches both dependencies. For an offline build, add the source
overrides to the configure command. Use Reticulum-C commit
`6216eaabba8a27d8378efd2ec6da7e68eda606c5` and the extracted Opus 1.6.1
release archive.
[Opus release and checksum](https://opus-codec.org/release/stable/2026/01/14/libopus-1_6_1.html)

```sh
cmake -S native -B build/native -DCMAKE_BUILD_TYPE=Debug \
  -DFETCHCONTENT_SOURCE_DIR_RETICULUM_C=/path/to/reticulum-c \
  -DFETCHCONTENT_SOURCE_DIR_OPUS=/path/to/opus-1.6.1
```

Use `-DRMOBL_BUILD_OPUS=OFF` for a Reticulum-C-only build.

For standalone Android libraries, configure with the NDK toolchain:

```sh
cmake -S native -B build/native-android-arm64 \
  -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-24 \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF
cmake --build build/native-android-arm64
```

For an x86-64 build, use `-DANDROID_ABI=x86_64` and a separate build
directory.

With Emscripten and [Node](https://github.com/nodejs/node), the native tests
can also be built as WebAssembly:

```sh
emcmake cmake -S native -B build/native-wasm -DCMAKE_BUILD_TYPE=Debug
cmake --build build/native-wasm
ctest --test-dir build/native-wasm --output-on-failure
```

## Branding and store artwork

The icon and feature graphic sources are in `assets/branding/`, and the
rendered Google Play images are in `store/google-play/`. See the
[Google Play notes](store/google-play/README.md) for the listing text,
regenerating the images, and building the signed bundle.

`store/app-store/` holds App Store screenshots for the iPhone 6.9-inch
(`iphone-6.9/`) and iPad 13-inch (`ipad-13/`) sizes: connect, peers, calling,
in a call, linked, receiving, contacts, and dark mode. `tool/store_screenshots.sh`
takes them again. Avoid showing real contact addresses or private keys. See the
[App Store checklist](store/app-store/README.md) for what else is needed. These
images alone do not make the app ready for the App Store.

## Releases

The `version` line in `pubspec.yaml` is the only place the app version is set,
as `MAJOR.MINOR.PATCH+BUILD`. Flutter passes it to Android, iOS, and web, and
**About RMobl** shows it. Increase `BUILD` for every release, since Android
and iOS require a higher build number for an upgrade.

To release, merge the version change into `main`, then tag that commit with
`v` followed by the version without the build number:

```sh
git tag -a v0.8.0 -m "RMobl 0.8.0"
git push origin v0.8.0
```

Pushing the tag is the release: there is no draft or approval step. The
release workflow checks that the tag matches `pubspec.yaml`, runs the CI
tests, publishes a GitHub release with the web build and the Linux package
attached, with the Codec2 source, and deploys the web build to <https://mondain.github.io/rmobl/>. If a
check fails, nothing is published. Edit the release afterwards to add notes to
the generated list.

A version with a suffix, such as `0.3.0-rc.1`, is published as a prerelease
and not deployed. Android and iOS packages are not attached because release
signing is not set up. To redeploy a release, run the **Pages** workflow from
its tag.

The Linux package is the one the CI job built and tested, packed by
`tool/package_linux.sh`. It is built on Ubuntu 24.04, which sets the oldest
system it runs on.

## License

[MIT](LICENSE). **About RMobl** lists the licenses of the bundled libraries,
under **View licenses**. Two kinds ask for more than their text:

- **Codec2** is under the LGPL 2.1. It is built as its own library, and releases
  that include it compiled carry its source.
- **`bluez` and `dbus`**, the Dart packages behind Bluetooth on Linux, are under
  the Mozilla Public License 2.0 and used unmodified. **About RMobl** says where
  to get their source. Their versions are written in `lib/native_licenses.dart`,
  and a test fails if they differ from `pubspec.lock`.

The C libraries' license texts are in `assets/licenses/`; update them when a
pinned version changes.
