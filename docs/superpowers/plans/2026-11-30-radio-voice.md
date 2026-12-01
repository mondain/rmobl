# Voice over radio Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Hold to talk works over an RNode, in a codec mode that fits the radio settings.

**Architecture:** The mode and bundle length are computed from the radio settings. The session packs coded frames into bundles carried in the existing link; the receiver decodes by the mode named in each bundle. Server voice is unchanged.

**Tech Stack:** Flutter 3.47.0, dart:ffi, libopus 1.6.1, Codec2 1.2.0 (commit 06d4c11e699b0351765f10398abb4f663a984f36).

**Spec:** `docs/superpowers/specs/2026-11-30-radio-voice-design.md`

## Global Constraints

- `pubspec.lock` does not change.
- No audio is sent or played until a caller is accepted; audio is only sent for a press of Hold to talk.
- The app never raises an airtime limit or changes a radio setting by itself.
- Server voice keeps its payloads: `[1, opus]` and `[2]`.
- At most 396 bytes of audio in a bundle; bundle at most 1.5 s; at most 70% of the channel.
- Codec2 is built for Android and the host only.
- Commits: no emoji, no co-author or "generated with" lines. Imports, not qualified names.

## Review Focus

- A bundle from an ended press, a duplicate or an unknown mode: not played, nothing breaks.
- Release before a bundle fills: what was said is sent before the end marker.
- A press when the peer is not yet accepted, or while receiving: nothing recorded or sent.
- The radio is lost or the app hidden mid-press: capture and playback stop, codecs are released.
- The radio stops taking packets: delay does not grow without bound.

---

### Task 1: Native codecs

**Files:** `native/opus_codec.{h,c}`, `native/opus_smoke.c`, create `native/codec2_codec.{h,c}`, `native/codec2_smoke.c`, `native/CMakeLists.txt`, `android/app/build.gradle.kts`

**Produces:**
- `rmobl_opus_profile` gains `RMOBL_OPUS_RADIO_8K = 2`, `RMOBL_OPUS_RADIO_6K = 3`: narrowband, constant bit rate, so 20 and 15 bytes per frame.
- Library `rmobl_codec2`: `rmobl_codec2* rmobl_codec2_create(int mode)` with modes 3200, 2400, 1600, 1200, 700; `rmobl_codec2_free`; `size_t rmobl_codec2_samples(const rmobl_codec2*)` (8 kHz); `size_t rmobl_codec2_bytes(const rmobl_codec2*)`; `int rmobl_codec2_encode(rmobl_codec2*, const int16_t *pcm, size_t samples, uint8_t *out, size_t capacity)` returning bytes or -1; `int rmobl_codec2_decode(rmobl_codec2*, const uint8_t *in, size_t size, int16_t *pcm, size_t capacity)` returning samples or -1.
- Frame sizes: 3200 160/8, 2400 160/6, 1600 320/8, 1200 320/6, 700 320/4.

- [ ] Failing smoke tests: constant Opus sizes over a tone; each Codec2 mode's sizes, a round trip with non-zero output, bad arguments rejected.
- [ ] `cmake -S native -B build/native && cmake --build build/native` fails; implement; `ctest --test-dir build/native` all pass.
- [ ] Commit "Add radio voice codecs".

### Task 2: Mode choice

**Files:** create `lib/radio/radio_voice.dart`, test `test/radio/radio_voice_test.dart`

**Produces:**
- `enum RadioVoice { opus8(1), opus6(2), codec3200(3), codec2400(4), codec1600(5), codec1200(6), codec700(7) }` with `id`, `frameMs`, `frameBytes`, `label`, `static RadioVoice? of(int id)`.
- `typedef VoicePlan = ({RadioVoice voice, int frames});` (`frames` per bundle), `Duration bundleLength(VoicePlan)`.
- `Duration radioPacketTime(RadioSettings, int audioBytes)`: mean channel wait plus air time, as `rnc_lora_mac.c` and `rnc_lora_phy.c`.
- `VoicePlan? chooseVoice(RadioSettings)`.

- [ ] Failing tests: SF6/500 chooses opus8 or opus6; SF8/500 codec3200 with 0.7 to 0.9 s; SF7/125 codec1600; SF8/125 codec700; SF9/125 null; every plan within 396 bytes, 1.5 s and 70%; SF8/500 time for 320 bytes of audio within 5% of the figure from the firmware formula (computed in the test from first principles, not from the code under test).
- [ ] Implement; `flutter test test/radio/radio_voice_test.dart` passes.
- [ ] Commit "Choose a radio voice mode from the settings".

### Task 3: Radio codecs in Dart

**Files:** create `lib/audio/resample.dart`, `lib/audio/radio_codec.dart`, `lib/native/codec2.dart`; modify `lib/native/opus.dart`, `lib/native/native_check_ffi.dart`, `native_status.dart`, `native_check.dart`, `lib/main.dart` (About); tests `test/audio/resample_test.dart`, `radio_codec_test.dart`

**Produces:**
- `abstract interface class RadioCodec { Uint8List? encode(Int16List frame20ms); List<Int16List> decode(Uint8List codedFrame); List<Int16List> silence(); void close(); }` where `encode` returns a coded frame once it has enough audio and `decode`/`silence` return 20 ms frames at 16 kHz.
- `RadioCodec createRadioCodec(RadioVoice)`; `OpusProfile.radio8k`, `radio6k`.
- `Int16List downsample(Int16List)` (16 to 8 kHz, low-pass first) and `upsample` (8 to 16 kHz), keeping state between calls.

- [ ] Failing tests: lengths halve and double; a 1 kHz tone keeps most of its level through both; a 6 kHz tone is much reduced going down; 40 ms modes emit one frame per two inputs (with a fake Codec2).
- [ ] Implement; tests and analyzer pass.
- [ ] Commit "Encode and decode radio voice".

### Task 4: Bundles in the session and on the screen

**Files:** `lib/network/packet_transport.dart` (`int get waiting`), `tcp_transport.dart` (0), `rnode_transport.dart` (queue length), `lib/ptt/ptt_connection.dart` (`VoicePlan? voice`), `radio_connection.dart`, `ptt_session.dart`, `ptt_panel.dart`, `lib/main.dart`, `ptt_platform_io.dart`; tests `test/ptt_radio_session_test.dart`, `test/ptt_connection_screen_test.dart`, `test/ptt_fakes.dart`

**Interfaces:**
- Bundle payload `[5, mode id, press, sequence, frames...]`; end over radio `[2, press]`.
- `PttSession(createRadioCodec: RadioCodec Function(RadioVoice))`.
- `PttSession.radioVoice` (`VoicePlan?`), non-null while a radio with voice is in use.

**Behaviour:** as spec 7.2 to 7.5. A bundle is dropped instead of sent while `transport.waiting >= 2`, with "The radio cannot keep up". Silence timeout two bundle lengths plus 1 s. Linked message: "Ready to talk" with voice, "Linked. Voice is not available at these settings." without. Beside Hold to talk: "Voice: <label>, about <n> s behind"; without an entered airtime limit also "No airtime limit is set: the radio may allow under a minute of talking an hour."

- [ ] Failing session tests: bundle sent when full; part bundle then end on release; nothing before acceptance or while receiving; received bundles decoded in order with silence for a gap; ended, duplicate and unknown-mode bundles ignored; timeout does not end a press; backlog drops audio but not the end; server payloads unchanged; disconnect mid-press releases codecs.
- [ ] Failing widget tests: label and airtime notice; no voice at SF9/125 with talk disabled.
- [ ] Implement; `flutter test` and `flutter analyze` pass.
- [ ] Commit "Talk over radio".

### Task 5: Documentation and bench test

**Files:** `README.md`, `assets/licenses/codec2.txt`, `lib/native_licenses.dart`

- [ ] Add the licence; update the README (modes, delay, airtime, what is untried). `flutter test`, `flutter build apk --release`.
- [ ] On the Moto and XIAO: About reports Codec2 working; connect at the user's settings and see the voice line.
- [ ] Bench with the user and a second radio: speech both ways at SF8/500 and SF6/500, delay, a 30 s press. Record only what was observed.
- [ ] Commit "Document voice over radio".
