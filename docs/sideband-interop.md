# Sideband interoperability

RMobl’s first interoperability target is stock [Sideband](https://github.com/markqvist/Sideband) 2.0.1. That
release advertises full-duplex [LXST](https://github.com/markqvist/LXST) telephony and direct half-duplex
push-to-talk. RMobl uses [Reticulum-C](https://github.com/mondain/reticulum-c) for the underlying transport and
[libopus](https://github.com/xiph/opus) for raw audio packets.
[Sideband 2.0.1 release notes](https://github.com/markqvist/Sideband/releases/tag/2.0.1)

## Where this stands

Text messages can be exchanged with Sideband while both are connected, using
LXMF; see [LXMF messages](#lxmf-messages). RMobl's other message format,
`rmobl.pm`, is read only by RMobl.

No voice interoperability exists yet. RMobl's calls and push-to-talk work
between RMobl installs only: they use its own destination name, `rmobl.ptt`,
and its own link signaling, caller approval and presence messages. None of it
is based on observed Sideband or LXST behavior.

What does carry over is the identity. RMobl can import the Reticulum identity
from a Sideband backup, and shows its LXMF address for checking.

The phone used for the observations below runs Sideband 2.3.0, newer than the
2.0.1 target. Choose which release to target before collecting call evidence.

## Implementation inputs

Use public protocol descriptions, endpoint observations from stock
installations under our control, and independently generated test
fixtures. For each wire behavior, record the source or observation,
peer version, setup, input, and reproducible result. Keep Sideband
and LXST implementation source out of the adapter’s inputs.
[LXST project status and license](https://github.com/markqvist/LXST#project-status--license)

## Evidence so far

| Check | Result |
| --- | --- |
| Linux Debug | Seven host smoke tests passed. |
| Standalone WebAssembly with [Emscripten](https://github.com/emscripten-core/emscripten) and [Node](https://github.com/nodejs/node) | The Opus codec and encrypted-link smoke tests passed. |
| Android NDK | The native libraries built for ARM64 and x86-64. |
| iOS | The app links the libraries statically. Push-to-talk between Android and iOS devices through a Reticulum node reached over Wi-Fi worked in a hand test. |
| RMobl to RMobl push-to-talk on Android phones | Worked in a hand test on a Pixel 10 Pro XL (Android 17) and a Pixel 4 XL (Android 13), with `rnsd` reached over USB. |
| RMobl to RMobl calls | Worked in hand tests between Android phones, between an iPhone and Android phones, and between the Linux build and a phone. |
| RMobl on Linux over an RNode radio | Push-to-talk over a USB radio was heard clearly both ways, against a phone. Over a Bluetooth radio, only tones have been sent. |
| Sideband identity backup | Imported; see below. |
| Live Sideband calls or push-to-talk | Pending. No stock peer has been observed. |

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

LXST destination and call setup, media framing, and half-duplex floor
control still need evidence from a stock peer. The app's full-duplex calls use
RMobl's own protocol, so they are not evidence of interoperability.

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

### LXMF messages

- Peer version: Sideband 2.3.0 on a Pixel 10 Pro XL, Android 17, over TCP to a
  test program on a computer. LXMF and Sideband source were not used.
- A message is the 16 byte destination, the 16 byte source, a 64 byte Ed25519
  signature and a MessagePack list of time (float 64), title (bytes), content
  (bytes) and fields (map). The title comes before the content.
- The signature covers destination, source, payload and the SHA-256 of those
  three. It verified against the key in the sender's announce.
- In a single packet the destination is left out. A message sent that way with
  the destination in front was not shown.
- Sideband sent over links, as a Resource when the message was large, and
  compressed some of them with BZip2. With an icon and telemetry attached, even
  a five letter message was about 480 bytes; to a contact not marked trusted it
  was 136.
- Announce application data was a list of the display name (bytes), nil, `[0]`
  and nil.
- Results with RMobl's messaging code: messages of 5 and 599 characters from
  Sideband arrived with good signatures and showed as delivered. Replies of 23
  characters (one packet) and 530 (Resource over a link) were shown by
  Sideband and confirmed to the sender.
- With version 0.8.0's message screens, through one local transport node:
  short and long messages from RMobl to Sideband were delivered, as were three
  replies from Sideband. An earlier first reply showed "Waiting for path", then
  "Establishing link", then failed after about two minutes. No packets were
  captured, it did not recur in three more tries, and the cause is unknown.
- With RMobl using an identity imported from Sideband, both apps on one phone
  have the same messaging address, so they cannot write to each other, and a
  message from elsewhere can reach either.
- Not tried: titles sent by Sideband, attachments, propagation nodes, a public
  network, and radio.

## Compatibility acceptance

Use a private test network with fresh identities and a stock Sideband
2.0.1 peer. Record the platform, release asset, and Reticulum interface
configuration with each result. Start with a local TCP link so radio
airtime and loss do not obscure differences in call behavior.

1. Start a call from RMobl, answer in Sideband, and check that known
   speech plays intelligibly in both directions. Hang up in Sideband
   and verify both peers release the session.
2. Start a call from Sideband and repeat with RMobl answering and
   hanging up. Check decline and unanswered-call cleanup as well.
3. Establish a half-duplex call. Hold and release Push to Talk in both
   apps and verify the other peer can take the floor. Try overlapping
   presses and confirm the session returns to a usable state.

Compatibility remains unverified until the tests run with the stock peer.
