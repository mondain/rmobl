# Sideband voice interoperability

RMobl’s first interoperability target is stock [Sideband](https://github.com/markqvist/Sideband) 2.0.1. That
release advertises full-duplex [LXST](https://github.com/markqvist/LXST) telephony and direct half-duplex
push-to-talk. RMobl uses [Reticulum-C](https://github.com/mondain/reticulum-c) for the underlying transport and
[libopus](https://github.com/xiph/opus) for raw audio packets.
[Sideband 2.0.1 release notes](https://github.com/markqvist/Sideband/releases/tag/2.0.1)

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
| Linux Debug | Three smoke tests passed. |
| Standalone WebAssembly with [Emscripten](https://github.com/emscripten-core/emscripten) and [Node](https://github.com/nodejs/node) | The Opus codec and encrypted-link smoke tests passed. |
| Android NDK | The native libraries built for ARM64 and x86-64. |
| Live Sideband 2.0.1 | Pending. The development sandbox blocked the sockets needed to run a stock peer. |

- `reticulum_smoke` checks a known hash through the linked Reticulum-C SDK.
- `opus_smoke` covers mono 20 ms encode/decode for both profiles,
  packet-loss concealment, and decoding a packet containing 120 ms of
  audio. [RFC 6716, section 2.1](https://www.rfc-editor.org/rfc/rfc6716.html#section-2.1)
- `opus_link_smoke` serializes encrypted [Reticulum](https://github.com/markqvist/Reticulum) packets, recovers
  the Opus bytes in both directions, decodes them to PCM, and verifies
  link teardown. It uses synthetic audio and a fixture-only packet context.

LXST destination and call setup, media framing, and half-duplex floor
control still need evidence from a stock peer. Call audio in the app and
testing on physical devices are also pending.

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
