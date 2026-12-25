# Testing RMobl through a public Reticulum server

RMobl has been tried mostly through a node on the local network or over USB.
This is how to try it through nodes run by other people, across the internet.

## Where testing stands

On 24 December 2026 two Android phones on Wi-Fi called each other through
`107.172.20.201:4242`. They listed each other within 15 seconds, the call rang
in about 2 seconds, and speech was fine both ways by ear. The call ran about
four minutes, then **Hang up** and **Disconnect from server** worked.

Push to talk was tried next through the same server, holding the button for
about 12 seconds on each phone. The other showed **Receiving**, and speech
sounded fine by ear.

An iPhone then called the Pixel through the same server, and speech was heard
in both directions. The call showed **Ringing** on the iPhone about 15 seconds
after **Start call**, and ended after 1 minute 46 seconds, sooner than planned.
The cause is not known. A second call the same way ran the planned 4 minutes,
until the test on the iPhone hung up.

| Test | Status |
| --- | --- |
| 1. Same server, both on Wi-Fi: listing and a call one way | Passed |
| 1. **Mute**, **Speaker**, **Decline** and a call the other way | Not tried |
| 1. Push to talk, both directions | Passed |
| 2. One phone on mobile data | Not tried |
| 3. Two different servers | Not tried |
| 4. Android and iPhone: a call from the iPhone | Passed |
| 4. Android and iPhone: a call to the iPhone, push to talk | Not tried |

## Before you start

On a public server, assume the following:

- **Strangers can see you.** Anyone running RMobl on the same network sees your
  destination in their list and can ring you. Do not accept callers you do not
  know.
- **The operator sees your IP address**, and when and how much you send. Voice
  and RMobl's messages between peers are encrypted.
- **Announces are limited.** Transport nodes limit how often a destination may
  announce, by default to about once an hour after a few extra announces. RMobl
  announces each time it connects, so connect once per phone and stay
  connected. After a few reconnections you may be unlisted for a while.
- **It is someone's volunteered bandwidth.** A call moves about 5 KB a second
  in each direction. Keep test calls to a few minutes.

You need two devices with RMobl 0.4.0. Older versions do not put network stamps
on their announces, and current Reticulum nodes drop those.

## Choosing a server

The Reticulum project's own public testnet has been decommissioned
([README](https://github.com/markqvist/Reticulum)). Community nodes are listed
at [directory.rns.recipes](https://directory.rns.recipes/) and
[rmap.world](https://rmap.world/). The Reticulum project does not run or
moderate them.

These accepted a TCP connection and passed announces during a one-minute listen
from the US West Coast on 24 December 2026. None asks for a network name or
passphrase, which RMobl could not supply.

| Host | Port | Time to connect | Announces in the minute |
| --- | --- | --- | --- |
| `107.172.20.201` (Sierra RNS) | 4242 | 34 ms | 87 |
| `45.77.109.86` (RNS_Transport_US-East) | 4965 | 89 ms | 94 |
| `dfw.us.g00n.cloud` (g00n.cloud Hub) | 6969 | 97 ms | 46 |
| `rns.wisco.network` | 4242 | 160 ms | 118 |

One minute says nothing about how reliable a node is, and hosts change. Check
one again before using it; any output above zero means it is sending:

```sh
timeout 20 nc 107.172.20.201 4242 | wc -c
```

## Steps

### 1. Same server, both on Wi-Fi

1. On each phone, select **Call**, **Server**, enter `107.172.20.201` and port
   `4242`, and select **Connect to server**. RMobl remembers these, so note your
   own node's address if you want to go back to it.
2. Wait up to two minutes for each phone to list the other. Save each other as
   contacts if not already saved, so strangers are easy to tell apart.
3. Call from the first phone, answer on the second, and talk both ways for a
   minute. Note any delay, gaps or cut-off words.
4. Try **Mute**, **Speaker** and **Hang up**, then call the other way and
   **Decline**.
5. Stay connected, select **Push to talk** and send a few short and one long
   transmission each way.

### 2. One phone on mobile data

Turn off Wi-Fi on a phone that has a data plan, connect it again, and repeat
step 1. Nothing needs to be opened on a router, since both phones make outgoing
connections.

Also try switching Wi-Fi off during a call. The connection is expected to drop;
note what each screen says and how long the other side takes to notice.

### 3. Two different servers

Connect one phone to `107.172.20.201:4242` and the other to
`rns.wisco.network:4242`, and repeat. This depends on the two nodes being
connected to each other through the wider network, and takes a longer path, so
allow more time for the phones to find each other.

If neither lists the other, type or choose the other's destination and start the
call; RMobl then asks the network for a path.

### 4. Android and iPhone

Repeat step 1 between an Android phone and an iPhone. The first connection on
iOS may ask for local network access.

### 5. Afterwards

Select **Disconnect from server** on both.

## If it does not work

| What you see | Likely reason | Try |
| --- | --- | --- |
| Could not connect | Server down, or port blocked on this network | The `nc` check above; another server; mobile data |
| Preparing to be discoverable | The stamp for this identity is being found, once | Wait |
| Connected, but the other phone is not listed | Announce limited, lost or not passed between nodes | Wait, call by destination, or try another server later |
| Call never rings | No path to the peer, or it is on a link with someone else | Check both are still connected, then call again |
| Rings, then drops or has long gaps | Slow or lossy path | Note the server and times; try the same-server test |

To collect the app's Android log while reproducing a problem:

```sh
adb -s <device-id> logcat --pid=$(adb -s <device-id> shell pidof org.gregoire.rmobl)
```

## Results

| Date | Test | Devices and networks | Server(s) | Listed after | Call | Push to talk | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2026-12-24 | 1, Pixel calls Moto | Pixel 10 Pro XL and moto g power (2026), Wi-Fi | `107.172.20.201:4242` | under 15 s | Rang in about 2 s; ran about 4 min, hung up cleanly | Not tried | Speech fine both ways, by ear |
| 2026-12-24 | 1, push to talk | Pixel 10 Pro XL and moto g power (2026), Wi-Fi | `107.172.20.201:4242` | Listed before linking | Not part of this run | Both directions, about 12 s each | Speech fine by ear |
| 2026-12-24 | 4, iPhone calls Pixel | iPhone and Pixel 10 Pro XL, Wi-Fi | `107.172.20.201:4242` | at once | Rang after about 15 s; ended at 1 min 46 s, cause unknown | Not tried | Speech heard both ways |
| 2026-12-24 | 4, iPhone calls Pixel, rerun | iPhone and Pixel 10 Pro XL, Wi-Fi | `107.172.20.201:4242` | at once | Ran 4 min, hung up from the iPhone | Not tried | Three short playback underruns in the Pixel log |
