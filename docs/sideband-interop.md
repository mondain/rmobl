# Sideband voice interoperability

RMobl’s interoperability target is current
[Sideband](https://github.com/markqvist/Sideband), 2.3.2 at the time of writing.
Older releases are not a goal. RMobl uses
[Reticulum-C](https://github.com/mondain/reticulum-c) for the underlying
transport and [libopus](https://github.com/xiph/opus) for raw audio packets.

## Direction

RMobl will not implement [LXST](https://github.com/markqvist/LXST), whose
license (CC BY-NC-ND 4.0) allows no derivatives. Instead, a Sideband service
plugin speaks RMobl's own protocol, starting with live push-to-talk. Sideband
is licensed CC BY-NC-SA 4.0, so the plugin takes that license and is kept in
`sideband-plugin/`, apart from RMobl's MIT code. This has not been checked by a
lawyer.

## Where this stands

The [plugin](#push-to-talk-plugin) has been tried on a computer, not yet with a
phone. It uses RMobl's own destination name, `rmobl.ptt`, link signaling,
caller approval and presence messages. None of that is based on observed
Sideband or LXST behavior, and a Sideband user without the plugin cannot be
reached.

What does carry over is the identity. RMobl can import the Reticulum identity
from a Sideband backup, and shows its LXMF address for checking.

## Implementation inputs

Use public protocol descriptions, endpoint observations from stock
installations under our control, and independently generated test
fixtures. For each wire behavior, record the source or observation,
peer version, setup, input, and reproducible result. Keep Sideband
and LXST implementation source out of the adapter’s inputs.

One exception: the example service plugin,
`docs/example_plugins/service.py` in the Sideband repository, was read on
24 December 2026 for the plugin interface, which is not otherwise documented.
It gives a subclass of `SidebandServicePlugin` with `service_name`, `start` and
`stop`, named by `plugin_class`.
See the
[LXST project status and license](https://github.com/markqvist/LXST#project-status--license).

## Evidence so far

| Check | Result |
| --- | --- |
| Linux Debug | Six host smoke tests passed. |
| Standalone WebAssembly with [Emscripten](https://github.com/emscripten-core/emscripten) and [Node](https://github.com/nodejs/node) | The Opus codec and encrypted-link smoke tests passed. |
| Android NDK | The native libraries built for ARM64 and x86-64. |
| iOS | The app links the libraries statically. Push-to-talk between Android and iOS devices through a Reticulum node reached over Wi-Fi worked in a hand test. |
| RMobl to RMobl push-to-talk on Android phones | Worked in a hand test on a Pixel 10 Pro XL (Android 17) and a Pixel 4 XL (Android 13), with `rnsd` reached over USB. |
| Sideband identity backup | Imported; see below. |
| Push-to-talk plugin in Sideband on a computer | Worked against RMobl's protocol code; see below. |
| Push-to-talk plugin with RMobl on a phone, or in Sideband on Android | Not yet tried. |
| Sideband's own calls and push-to-talk | Not pursued; they use LXST. |

- `reticulum_smoke` checks a known hash through the linked Reticulum-C SDK.
- `opus_smoke` covers mono 20 ms encode/decode for both profiles,
  packet-loss concealment, and decoding a packet containing 120 ms of
  audio. [RFC 6716, section 2.1](https://www.rfc-editor.org/rfc/rfc6716.html#section-2.1)
- `opus_link_smoke` serializes encrypted [Reticulum](https://github.com/markqvist/Reticulum) packets, recovers
  the Opus bytes in both directions, decodes them to PCM, and verifies
  link teardown. It uses synthetic audio and a fixture-only packet context.

In addition, `ptt_smoke` joins three push-to-talk instances through a relay
and covers links, payloads and presence messages. It tests RMobl's own
protocol, not interoperability.

### Sideband identity backup

- Peer version: Sideband 2.3.0 on a Pixel 10 Pro XL, Android 17.
- Source: names and sizes in the archives Sideband had saved to Downloads,
  listed with `tar -tzvf`. No file in them was opened.
- Observation: `sideband_backup_<date>_<time>.tar.gz` has one top folder,
  named `Backup` or `Sideband Backup` in the two archives seen. Directly in it
  is `primary_identity`, 64 bytes, the size of a Reticulum identity file.
  `reticulum/storage/transport_identity` is another file of the same size.
- Result: RMobl's import of a backup from that phone succeeded in a hand test.
  Whether the address it showed matched Sideband's was not recorded.
- Fixture: `test/fixtures/sideband_backup.tar.gz` was written with Python's
  `tarfile` using that layout and a made-up key.

## Plugin audio probe

A throwaway service plugin recorded three seconds, played them back and logged
the result.

| Sideband | Platform | Result |
| --- | --- | --- |
| 2.3.2 from PyPI, daemon mode | Linux, PipeWire through `libpulse-simple` | Loaded, recorded and played without error. Playback not judged by ear. |
| 2.3.0 on a Pixel 10 Pro XL | Android, through `pyjnius`, `AudioRecord` and `AudioTrack` | Loaded in the background service, recorded (peak 3334 of 32767) and played without error. Playback not judged by ear. |

On Android:

- Sideband needs microphone permission, granted in Android's settings, and
  access to the folder holding the plugin.
- Service plugins load in Sideband's background service. Swiping the app away
  does not restart that service; **Force stop** does.
- Plugin log lines appear in `logcat` under the `sidebandservice` tag.
- Recording was tried with Sideband just opened, not from the background or
  with the screen locked.

## Press-to-talk button probes

No plugin API for audio or for adding controls is documented, so each way was
tried with a throwaway service plugin on 24 December 2026.

| Way | Where | Result |
| --- | --- | --- |
| Kivy button added to Sideband's window | Linux, 2.3.2 | Worked. Press and release both arrived. Run on a virtual display. |
| Button inside Sideband's screens | Android | Not possible as far as seen: the service plugin loaded only in the background service, not in the process that draws the screen. |
| Floating button over other apps | Android | Not possible: Sideband does not request the overlay permission. |
| Notification button | Android, 2.3.0 | The notification appeared, but its tap could not reach the plugin: `org.kivy.android.GenericBroadcastReceiver` is missing from the build. |
| Web page on `127.0.0.1`, plugin records | Android, 2.3.0 | Press and release arrived, but Android silenced the microphone with Sideband off screen. |
| Web page on `127.0.0.1`, browser records and plays | Android, 2.3.0, Chrome | Worked: 296 Opus packets encoded in the browser, passed through the plugin and decoded again; microphone peak 20154 of 32767. |

With the browser doing the audio, the plugin needs no microphone permission
and only passes packets between the page and Reticulum. Not yet tried: the
screen locked, the service left running for a long time, a browser other than
Chrome, and this way on desktop. A real plugin must also stop other apps on
the device from using the page.

## Push-to-talk plugin

`sideband-plugin/rmobl_ptt.py` is a single file; its first lines say how to
install it. It serves the talk page on `127.0.0.1:8765`, at an address holding
a secret. You can be reached only while the page is open. A destination set to
Always accept stays so: the page cannot yet remove it.

Two things differ from a stock Reticulum destination or were learned by testing:

- Reticulum 1.6 ignores link requests without a network stamp unless a
  destination says otherwise, and RMobl sends none. The plugin sets its own
  destination's link request cost to 0.
- Reticulum 1.6.2 drops announces without a stamp even when its configuration
  sets `enforce_stamps = No`. RMobl's app stamps its announces.

On 24 December 2026, on Linux, with the plugin loaded in Sideband 2.3.2, the
page in headless Chrome 159 with a made-up microphone, and RMobl's
`native/ptt_bridge.c` as the other side over TCP: the two found each other, the
call was accepted on the page, 126 packets went each way, the microphone was
open only while the button was held, and RMobl's codec decoded every packet to
a 20 ms frame. Sideband shows the page's address in its log only when run with
`-v`.

Not yet tried: a phone running RMobl, Sideband on Android, a public server,
anyone listening to the audio, and browsers other than Chrome.

The tests are in `sideband-plugin/tests`:

```sh
cmake -S native -B build/host -DRMOBL_BUILD_HOST_PTT=ON \
  -DRMOBL_BUILD_OPUS=OFF -DRMOBL_BUILD_CODEC2=OFF -DBUILD_TESTING=OFF
cmake --build build/host --target rmobl_ptt_host
pip install rns==1.6.2 pytest playwright   # playwright uses your Chrome
RMOBL_PTT_LIB=$PWD/build/host/librmobl_ptt_host.so pytest sideband-plugin/tests
```

## Compatibility acceptance

Use a private test network with fresh identities and current Sideband. Record
the platform, version, and Reticulum interface configuration with each result.
Start with a local TCP link so radio airtime and loss do not obscure
differences in behavior.

1. Hold and release push-to-talk in RMobl and check that speech plays
   intelligibly on the Sideband side.
2. Talk from the Sideband side and check that it plays in RMobl.
3. Try overlapping presses and confirm the session returns to a usable state.

Compatibility remains unverified until these tests run.
