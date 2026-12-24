# Voice calls between RMobl devices

Status: approved 2026-12-24.

## Intent

Make **Call** carry a real two-way voice call between two RMobl devices through
a Reticulum node. Today it only flips a local "calling" state. Push-to-talk
works between Android and iOS, and calls reuse what it proved.

Calls with stock Sideband (LXST) are wanted later. Call signaling therefore
sits behind its own interface, so that another protocol can replace it without
touching the connection or the audio.

## Goals

- Call a listed or typed destination from either platform; the other rings.
- **Answer** or **Decline**; both sides hear each other at once; either hangs up.
- Intelligible on speakerphone without the other side hearing itself.
- One connection serves push-to-talk and calls. A device connected in either
  mode can be called.

## Not in this version

- Calls over a radio. **Call** says it needs a server connection.
- Calls while the app is in the background or the screen is locked. Leaving
  the app ends the call and disconnects, as now.
- System call integration (CallKit, ConnectionService), push wake-up, Bluetooth
  headset routing beyond what the system does by itself.
- Video, group calls, call history, Sideband or LXST interoperability.
- Web: **Call** stays a labelled demonstration there.

## Approaches

1. Add calls to `PttSession`. Least code, but one class of about 800 lines
   would hold two protocols, and replacing call signaling would mean
   untangling them.
2. **Chosen:** a shared connection core with push-to-talk and calls on top.
   One connection and one destination. It reorganises working code first.
3. A separate call stack with its own destination name and connection. Closest
   to LXST, but each phone would appear twice and need a second stamp.

## Parts

- **Core** (taken out of `PttSession`): connecting, identity, network stamp,
  announcing, peers and presence, the one link, trusted and declined callers.
- **Push-to-talk** on the core: behaves as now.
- **Call** on the core: call state, media and timers.
- **Call signaling**: an interface that sends offer, answer and decline and
  reports them. The first implementation is RMobl's, below.

Use the existing `rmobl.ptt` destination and link. No native protocol change is
expected.

## RMobl call signaling

Link payloads start with a type byte; 1 to 5 are taken by push-to-talk.

| Byte | Message | Sent by |
| --- | --- | --- |
| 6 | call offer | caller, when the link is up, repeated until answered |
| 7 | call answer | called side, and again for each further offer |
| 8 | call decline | called side, before closing the link |
| 9 | call audio: 16-bit big-endian sequence number, one Opus frame | both |
| 10 | ringing: the offer arrived and the user is being asked | called side |
| 11 | still in the call | both, every 2 seconds while sending no audio |

- Hanging up closes the link.
- An offer turns the link into a call, whatever push-to-talk state it is in.
- A call always rings. A contact set to be accepted automatically is still
  asked, because answering opens the microphone.
- Unanswered for 30 seconds, the call ends on both sides.
- A device with a link ignores other callers, as now, so a busy device looks
  like one that does not answer.
- An older RMobl ignores the offer and shows a push-to-talk caller. A new one
  may also send push-to-talk accept before the offer reaches it, so accept
  alone means nothing to a caller. If it has had accept, and no ringing or
  answer in the 10 seconds after, the caller is told the other device does not
  support calls, and the link is closed. (my call)
- In a call, 10 seconds with nothing from the other side ends it, so a lost
  hang-up or a dropped network cannot leave the microphone open. (my call)
- **Decline** turns down that call only. The next one rings again, and
  push-to-talk's declined list is not affected. (my call)

## Audio

- Opus, 16 kHz mono, 20 ms frames at 16 kb/s: 50 packets a second each way.
- Microphone and playback run together for the whole call. **Mute** stops
  sending; **Speaker** switches between earpiece and loudspeaker. Calls start
  on the earpiece.
- A jitter buffer in Dart orders packets by sequence number, holds about 60 ms,
  conceals a lost frame with Opus, drops late ones, and never lets more than
  200 ms wait.
- Echo cancellation: the voice communication mode on Android, for playback as
  well as capture; voice processing on iOS. The native audio code gains a call
  mode; push-to-talk audio stays as it is.
- If the microphone or speaker is lost, for example to a phone call, the RMobl
  call ends and says why.

## Ringing

- An incoming call rings and vibrates, as a phone call does, and follows the
  phone's silent and vibrate settings. Android uses the user's default
  ringtone; iOS has no way to play it, so the app plays its own. (my call)
- The caller hears a ringing tone once the other side says it is ringing.
- Both stop on answer, decline, cancel, timeout, hang-up or leaving the app.
- A phone can only ring while the app is open.

## Screen

- **Call** and **Push to talk** share the connection controls, the peer list
  and the destination box. Switching between them no longer disconnects.
- **Call** shows: **Start call**; while ringing, **Cancel**; in a call, the
  peer's name or destination, the time, **Mute**, **Speaker** and **Hang up**.
- The screen stays on during a call. On the earpiece the proximity sensor
  turns it off at the ear, so a cheek cannot press **Hang up**. (my call)
- An incoming call is shown in either mode, with **Answer** and **Decline**.
  After answering an unsaved caller, the save-contact prompt appears.
- The mode cannot be switched during a call.

## Order of work

1. Take the core out of `PttSession`, with the existing tests passing
   unchanged.
2. Call signaling and call state, tested with the fakes.
3. Native audio call mode, ringing and the jitter buffer.
4. Screen.

Each step leaves the app working.

## Done when

- Unit and widget tests cover offer, answer, decline, cancel, timeout, hang-up,
  a lost offer, answer or hang-up, an older peer, and the jitter buffer.
- By hand, an iPhone and an Android phone hold a call in both directions on
  speaker without obvious echo, and each side can start and end it.

## Left to the builder

Class and file names, the shape of the signaling interface, the jitter buffer's
internals, the native audio API, and the exact wording of messages.
