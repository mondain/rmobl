# Live push-to-talk between Sideband and RMobl

## Intent

A Sideband user and an RMobl user talk by push-to-talk, live, over Reticulum.
RMobl does not implement LXST, whose license allows no derivatives. Instead a
Sideband service plugin speaks RMobl's own protocol, and serves a web page where
the Sideband user holds a button to talk.

## Goals

- From a stock RMobl, talk with a person running Sideband and the plugin, in
  both directions, through a Reticulum node on TCP.
- The Sideband user has a real press-and-hold button.
- One plugin and one page for desktop and Android.

## Not in this version

- Two-way calls, radios (RMobl codes voice with Codec2 there), video, groups.
- Sideband's own voice calls or push-to-talk. A Sideband user without the
  plugin cannot be reached.
- iOS: Sideband does not run there. An iPhone running RMobl is a normal peer.
- A button inside Sideband's screens.
- Ringing or receiving while the page is closed.

## Would make it a failure

- Audio played or sent before the user has accepted the peer.
- The microphone open while the button is not held.
- Another app or web site on the device being able to talk, listen or accept.
- Any change needed in the RMobl app.
- Code or protocol taken from Sideband's or LXST's implementation.

## Approaches

| Way | Trade-off | |
| --- | --- | --- |
| Page served by the plugin; the browser records and plays | Works on Android and needs no microphone permission in Sideband; the page must be open | **Chosen** |
| Button added to Sideband's window on desktop, page on Android | Nicer on desktop; two interfaces and audio code to maintain | Not chosen |
| Plugin records and plays, no button (voice activation) | No page; open microphone, and Android mutes it off screen | Not chosen |

What was tried is in the [interop notes](../../sideband-interop.md). On the
Pixel 10 Pro XL the browser encoded Opus, sent it through a probe plugin and
decoded it. The page has not been tried on desktop.

## Parts

```
Chrome or other browser          Sideband (plugin)              RMobl
 microphone, speaker    HTTP      Reticulum destination  link
 Opus encode, decode  <------->   "rmobl.ptt"          <------->
 Hold to talk                     protocol, floor
```

- **Plugin:** a single file, since files in Sideband's plugin folder are taken
  to be plugins. It uses Python's standard library and Reticulum's public API,
  on the Reticulum instance Sideband already runs, and on Android `pyjnius`, to
  post the notification (the builder check raised this; my call). It never
  touches audio.
- **Page:** served by the plugin. Records, encodes, decodes and plays. Holds no
  protocol logic.

## The page

- **Status** in words: not connected, waiting, ready to talk, talking,
  receiving.
- **Your destination**, to give to the other person.
- **People:** RMobl destinations heard, and a box to enter one. Choosing one
  asks to talk with them.
- **Incoming caller:** Accept, Decline, Always accept.
- **Hold to talk**, and **End** to close the link.
- **Allow microphone**, shown until the browser has granted it.

The browser must support WebCodecs audio. If it does not, the page says so.

## Reaching the page

- It listens on `127.0.0.1` only, on a fixed port.
- The address contains a random secret made on first run. Requests without it,
  or with a `Host` or `Origin` other than the page's own, are refused.
- On Android the plugin posts a notification; tapping it opens the address in
  the browser. A tap that opens a link needs no code in the plugin, unlike a
  notification button. On desktop it opens the browser and logs the address.
- One page at a time: a newly opened one takes over.

The plugin is **present** only while a page is connected: it announces and
accepts links then, and says it is leaving when the page goes.

## Between browser and plugin

Events go to the page as server-sent events; the page's actions and audio go to
the plugin as POST requests. Opus packets are sent as they are made, a few to a
request, mono, in 20 ms frames at 16 kb/s. A packet must fit in 399 bytes.

## RMobl's protocol

This is what the plugin must do. It is defined by RMobl's `native/ptt_bridge.c`,
`lib/link/link_session.dart` and `lib/ptt/push_to_talk.dart`.

**Destination:** `rmobl.ptt`, single, inbound, on the plugin's own identity.

**Announces:** sent when the plugin becomes present. On hearing another
`rmobl.ptt` announce, send that peer a *here* message, not again within 10 s.

**Presence messages:** a single packet, encrypted to the recipient:

| Bytes | Content |
| --- | --- |
| 64 | sender's public key |
| 8 | big-endian time in milliseconds, always greater than the last sent |
| 1 | 1 here, 2 leaving |
| 64 | signature over the text `rmobl.ptt presence`, the recipient's destination, then the 73 bytes above |

Ignore a message that fails to verify or is not newer than the last from that
sender. Send *here* to listed peers every 30 s, drop a peer not heard for 100 s,
and send *leaving* on going.

**Link:** one at a time. While there is one, further link requests go
unanswered, so that the caller can try again: the destination stops accepting
links, and starts again when the link ends. The caller identifies itself on the
link; the called side does nothing until it has. The link ends when its peer
says it is leaving or is not heard for 100 s; any link packet counts as hearing
it.

**Link packets,** by first byte:

| Byte | Meaning | Rule |
| --- | --- | --- |
| 3 | accept | Sent by the called side. No audio either way before it. |
| 4 | ask | Sent by a waiting caller every 2 s; answer with accept if already accepted. |
| 1 | audio | Followed by one Opus packet. |
| 2 | end | The transmission is over. 500 ms without audio also ends it. |

Other first bytes are ignored. RMobl in Call mode then reports that the other
device does not support calls, which is correct.

A caller not accepted within 30 s is hung up. A peer chosen by the user, or set
to Always accept, is accepted at once. As in RMobl, a peer once chosen or
accepted stays accepted, and a declined one is ignored until chosen, for as
long as the plugin stays present. **End** does not undo this. A reload of the
page, or another page taking over within 5 s, keeps the plugin present and the
link open (my call).

**Floor:** one side talks at a time. Audio arriving while the button is held is
dropped, and the button does nothing while receiving.

## Kept by the plugin

Its identity, the page's secret and the always-accept list, in Reticulum's
storage directory, which on Android is private to Sideband. Never in the plugin
folder, which is in shared storage there.

## Errors

| Case | Behaviour |
| --- | --- |
| Port in use | Log it, and on Android say so in a notification. |
| Page closed or browser suspended | End the link, send *leaving*. |
| Link lost | Say so on the page; do not call again by itself. |
| Peer unknown | Ask the network for a path, and call when it is heard. |
| Microphone refused | Listening still works; the button says why it cannot talk. |

## Testing

- The protocol and floor rules, apart from Sideband and the browser, with
  automated tests, including signed messages against fixtures made by RMobl's
  own code.
- The plugin with RMobl on a phone through a local test node, on desktop first,
  then on the Pixel.
- Then through a public server.

## Order of work

1. Prove the two Reticulum implementations agree: the plugin announces, RMobl
   lists it, and a link opens both ways.
2. Listening: audio from RMobl plays in the page.
3. Talking.
4. Android: notification, private storage, the Pixel.

## Not yet known

- Whether Sideband's Reticulum puts a network stamp on the plugin's announces.
  Nodes running Reticulum 1.6.2 drop announces without one. Step 1 settles it.
  If it does not, work continues against a node that does not enforce stamps,
  and we stop to decide what to do before any public use (my call).
- Whether the plugin can find Reticulum's storage directory on Android.
- How long Android keeps the page and Sideband's service running, and what
  happens with the screen locked.

## Where it lives, and its license

In `sideband-plugin/` in this repository, apart from the app. **To decide:** its
license. It subclasses a class of Sideband's, which is CC BY-NC-SA 4.0. Under
that reading the plugin would take the same license; otherwise it could be MIT
like RMobl. This has not been checked by a lawyer. Building can start before
this is decided; publishing the plugin waits for it.

## Left to the builder

The port, the page's appearance, how many Opus packets go in a request, and the
layout of stored files.
