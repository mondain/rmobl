# RMobl

Android, iOS, and web voice app scaffold for
[Reticulum](https://github.com/markqvist/Reticulum). The Flutter preview has
a main screen with a Reticulum destination field, a full-duplex call mode,
and a half-duplex push-to-talk mode. Calls are simulated and use no
microphone, playback, or network access. Push-to-talk is live on Android (see
[Android push-to-talk](#android-push-to-talk)) and simulated elsewhere. The
web app can also exchange Reticulum announces through a USB radio (see
[Web radio](#web-radio)). The Android app packages the native Reticulum-C
and Opus libraries, **About RMobl** reports whether they work on the device,
and **Device tests** checks its audio and exchanges Reticulum announces over
TCP.

## Run the preview

Use [Flutter](https://github.com/flutter/flutter) 3.47 with [Dart](https://github.com/dart-lang/sdk) 3.13. Set up the Android SDK and JDK for Android,
or Xcode on macOS for iOS. Start an emulator or simulator, or connect a
device, then run:

```sh
flutter pub get
flutter run
```

Android builds also compile the native libraries. They need CMake 3.22.1
and the NDK from the Android SDK, which Gradle can install, and Git. The
first build downloads the Reticulum-C and libopus sources.

Enter a 32-character Reticulum destination such as
0123456789abcdef0123456789abcdef. Select Call to start and end a demo call
or select Push to talk and hold the talk button. Releasing or cancelling
the press, or leaving the foreground, ends the demo transmission.

Open **Contacts** to save a name and Reticulum destination on this device.
Tap a contact to use its address on the main screen. Use the contact’s
menu to edit or delete it. Use **Appearance** to choose System, Light, or
Dark. The app remembers your selection on the device or in the browser.
**About RMobl** shows the app description and open-source licenses.

```sh
flutter analyze
flutter test
flutter build apk --debug
flutter build ios --simulator
```

With an Android device or emulator connected, check that the packaged
libraries load and run:

```sh
flutter test integration_test -d <device-id>
```

The audio tests are skipped unless the microphone permission is granted. To
run them, install a debug build with its permissions granted first:

```sh
flutter build apk --debug
adb -s <device-id> install -r -g build/app/outputs/flutter-apk/app-debug.apk
flutter test integration_test/audio_test.dart -d <device-id>
```

## Android push-to-talk

Two Android devices running RMobl can talk through a Reticulum node that has
transport enabled and a `TCPServerInterface` without interface access codes.
On a computer both devices can reach, add this to the Reticulum configuration,
replacing the address with that computer's, and start `rnsd`:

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

The button at the end of the destination box chooses a saved contact, and the
box shows the contact's name when the destination is one.

On each device, select **Push to talk**, enter the host and port, and select
**Connect**. The other device appears in the list once it connects. Tap it.
The other device shows your destination with **Accept** and **Decline**; once
it accepts, both show **Ready to talk**. Hold **Hold to talk** while speaking.
Android asks for the microphone the first time; hold again after allowing it.
The microphone runs only while the button is held.

No audio is sent or played until a caller is accepted. A request that is not
answered in 30 seconds is dropped. Choosing a destination yourself accepts it
in advance, so it can call you back without asking. Accepted and declined
callers are remembered until you disconnect.

**Always accept** saves the caller as a contact whose calls are accepted
without asking. The **Accept calls automatically** switch on a contact turns
this on or off. While you are connected, such a contact can start playing audio
on your device at any time. Before saving one, check the destination with the
person you expect, over a channel you trust.

Audio is Opus at 16 kb/s in an encrypted Reticulum link between the two
devices. It is half-duplex: while one side talks, the other cannot. There is
one link at a time, and a device that already has one ignores other callers,
so anyone who can reach the node can keep it busy for a while. Leaving the app
or switching to **Call** disconnects, so there is no background listening.

### Who is there

A device announces itself when it connects. After that, devices that list each
other exchange small messages, encrypted to the recipient and signed by the
sender: one every 30 seconds to say it is still there, and one on disconnecting.
A device that disconnects, switches to **Call** or leaves the app is removed
from the others' lists, any link to it ends, and they show that it
disconnected. One that goes silent, for example because it lost the network or
the app was killed, is removed after about 100 seconds as no longer reachable.

Transport nodes limit how often a destination may announce, by default to about
once an hour after a few extra announces. RMobl announces each time it
connects, so a device that has connected more than a few times within an hour
can become **unreachable** through a default node until the limit passes: it is
not listed, and calling it does not work. On a node you control, the
`announce_rate_target` line below avoids this.

### Identity

Each device creates a push-to-talk identity the first time it connects and
keeps it, so its `rmobl.ptt` destination stays the same. The private key is
encrypted with a key in the Android Keystore and left out of backups, so
uninstalling or clearing the app's data loses it. A stable destination also
lets others on the network recognize your device.

While disconnected, **Export identity** shows the private key as Base32 text,
the form Sideband and `rnid -B` use, and can copy it. **Import identity**
replaces this device's identity with a pasted key in Base32, or in the hex or
Base64 forms of `rnid`, or with the one in a file you choose: a Sideband backup
(`sideband_backup_*.tar.gz`, from which only `primary_identity` is read), a
Reticulum identity file, or a text file holding a key. A Sideband backup also
contains your messages, so delete it when you no longer need it. Before you
replace the identity, the dialog shows the **Sideband address** (the LXMF
delivery destination) of the key. Check that it matches what Sideband shows. Anyone with the key can impersonate you and read what
is sent to you. Importing a Sideband identity gives RMobl the same Reticulum
identity, but not the same destination: Sideband's messaging address and
RMobl's push-to-talk destination are derived from different names. The backup
reader follows the layout of a Sideband 2.3.0 backup. Moving an identity from
RMobl to Sideband has not been tried.

This works between RMobl installs only. It does not interoperate with
Sideband or LXST.

## Android device tests

On Android, **Device tests** in the app bar opens checks that are separate
from calls and push-to-talk.

**Audio loopback** records up to 10 seconds from the microphone at 16 kHz
mono in 20 ms frames, encodes each frame with Opus, and plays the decoded
audio after you select **Stop and play**. Nothing is stored or sent. The
microphone starts only when you select **Record**, and Android asks for
permission the first time. Leaving the screen or the foreground stops it.

**Reticulum over TCP** connects to the host and port you enter, using the
HDLC framing of a Reticulum `TCPServerInterface` without interface access
codes. **Send announce** announces this device's `rmobl.node` destination,
and valid announces from others are listed. Nothing is sent until you ask.
The identity is generated in memory and changes when the app restarts.
Leaving the screen or hiding the app disconnects. To try it on your own
machine, add this interface to a Reticulum configuration, start `rnsd`,
and connect the Android emulator to `10.0.2.2`:

```ini
  [[RMobl test server]]
    type = TCPServerInterface
    enabled = yes
    listen_ip = 127.0.0.1
    listen_port = 4242
```

The iOS build command requires macOS and Xcode.

## WebAssembly preview

Use a browser that supports Flutter’s WebAssembly renderer to run the
same preview on the web:

```sh
tool/build_web_native.sh
flutter run -d chrome --wasm
flutter build web --wasm --no-web-resources-cdn
```

The first command compiles Reticulum-C into `web/native/` and needs
[Emscripten](https://github.com/emscripten-core/emscripten), CMake, Git, and
Node. Without it the app still runs, but the radio cannot connect.

Serve all of `build/web/` over HTTP or HTTPS, with `.wasm` responses served
as `application/wasm`. For deployment under a subpath, pass
`--base-href /your-path/` when building. Flutter includes a JavaScript
fallback for browsers that cannot run the Wasm build. See the
[Flutter WebAssembly deployment guide](https://docs.flutter.dev/platform-integration/web/wasm)
for browser and server details.

Web contacts and appearance preferences are saved in the browser’s local
storage for the current site. The native codec and transport also have a
separate WebAssembly test build.

## Web radio

In browsers with Web Serial, such as desktop Chrome and Edge, the **Radio**
button connects to an RNode on USB (firmware 1.52 or newer). The page must
be served over HTTPS or from localhost.

Enter the frequency, bandwidth, spreading factor, coding rate, and transmit
power. There are no defaults, so use only values you are allowed to transmit
with where you are, and observe any duty cycle limit. **Connect** turns the
radio on to receive. Nothing is transmitted until you select **Send
announce**. Announces with a valid signature are listed with their
destination and signal figures. Leaving the screen turns the radio off.

Each session uses a new identity and the destination name `rmobl.node`.
This first version exchanges announces only: no links, messages, or voice.
Common LoRa settings carry less than the Opus profiles need.

## Versioning and releases

The `version` line in `pubspec.yaml` is the only place the app version is
set, as `MAJOR.MINOR.PATCH+BUILD`. Flutter passes it to Android, iOS, and
web, and **About RMobl** shows it. Increase `BUILD` for every release,
since Android and iOS require a higher build number for an upgrade.

To release, merge the version change into `main`, then tag that commit
with `v` followed by the version without the build number:

```sh
git tag -a v0.1.0 -m "RMobl 0.1.0"
git push origin v0.1.0
```

The release workflow checks that the tag matches `pubspec.yaml`, runs the
CI tests, and creates a draft GitHub release with the web build attached.
Review the draft and publish it. A version with a suffix, such as
`0.2.0-rc.1`, is marked as a prerelease. Android and iOS packages are not
attached because release signing is not set up.

Publishing a release also deploys the WebAssembly build of its tag to
<https://mondain.github.io/rmobl/>. Prereleases are not deployed. To
redeploy a release, run the **Pages** workflow from its tag.

## Native Opus and Reticulum-C

The CMake project pins [Reticulum-C](https://github.com/mondain/reticulum-c) v0.9.2 and
[libopus](https://github.com/xiph/opus) 1.6.1. Opus is the
default codec choice for calls and push-to-talk. It uses mono 20 ms frames
at 16 kb/s wideband by default, with a 12 kb/s narrowband profile for
constrained links. [Codec2](https://github.com/drowe67/codec2) remains a candidate for a future low-airtime
radio profile.

The native tests cover Opus encoding and decoding and pass synthetic
audio in both directions over an encrypted Reticulum-C link. Linux and
standalone WebAssembly tests passed, and the Android native libraries
built for ARM64 and x86-64. The Android app builds both libraries into
the APK for ARM64, 32-bit ARM, and x86-64, and calls a self-check in each
from Dart. The Android app has Dart bindings for the codec, announces,
push-to-talk links, and TCP framing. Calls still need media transport and
[LXST](https://github.com/markqvist/LXST) call signaling. See the
[Sideband interoperability notes](docs/sideband-interop.md) for the
compatibility target and acceptance tests.

With Git, a C compiler, and [CMake](https://github.com/Kitware/CMake) 3.22 or newer:

```sh
cmake -S native -B build/native -DCMAKE_BUILD_TYPE=Debug
cmake --build build/native
ctest --test-dir build/native --output-on-failure
```

CMake normally fetches both dependencies. For an offline build, add the
source overrides to the configure command. Use Reticulum-C commit
`744f1032c2b90820e6254501b9e7269dbe2b08da` and the extracted Opus 1.6.1
release archive. [Opus release and checksum](https://opus-codec.org/release/stable/2026/01/14/libopus-1_6_1.html)

```sh
cmake -S native -B build/native -DCMAKE_BUILD_TYPE=Debug \
  -DFETCHCONTENT_SOURCE_DIR_RETICULUM_C=/path/to/reticulum-c \
  -DFETCHCONTENT_SOURCE_DIR_OPUS=/path/to/opus-1.6.1
```

Use `-DRMOBL_BUILD_OPUS=OFF` for a Reticulum-C-only build.

For the standalone Android libraries, configure with the NDK toolchain:

```sh
cmake -S native -B build/native-android-arm64 \
  -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-24 \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF
cmake --build build/native-android-arm64
```

For an x86-64 build, use `-DANDROID_ABI=x86_64` and a separate build
directory. Each build emits `librmobl_opus.so` and `librmobl_reticulum.so`.

With [Emscripten](https://github.com/emscripten-core/emscripten) and [Node](https://github.com/nodejs/node), the codec and encrypted-link smoke tests can also
run as standalone WebAssembly executables:

```sh
emcmake cmake -S native -B build/native-wasm -DCMAKE_BUILD_TYPE=Debug
cmake --build build/native-wasm
ctest --test-dir build/native-wasm --output-on-failure
```
