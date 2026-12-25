# RMobl push-to-talk for Sideband. A service plugin that speaks RMobl's own
# push-to-talk protocol over Reticulum and serves a page to talk from.
#
# To use it: copy this one file into Sideband's plugin folder, enable service
# plugins and choose that folder in Sideband's settings, then restart Sideband
# (on Android, Force stop it). The talk page opens in the browser; on Android,
# tap the notification. The other side is a stock RMobl connected to the same
# Reticulum network. See docs/sideband-interop.md for what has been tried.
#
# Licensed under CC BY-NC-SA 4.0; see LICENSE beside this file. The rest of the
# RMobl repository is MIT licensed.

import base64
import hmac
import json
import os
import queue
import secrets
import select
import threading
import time
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import RNS

APP, ASPECT = "rmobl", "ptt"

HERE, LEAVING = 1, 2

# A presence message: the sender's public key, a big-endian time in
# milliseconds that only grows, the kind, and the sender's signature over a
# context label, the recipient and those three.
_PRESENCE = b"rmobl.ptt presence"
_KEY, _STAMP, _KIND, _SIGNATURE = 64, 8, 1, 64
_SIGNED = _KEY + _STAMP + _KIND


def presence_pack(identity, recipient, stamp_ms, kind):
    body = identity.get_public_key() + stamp_ms.to_bytes(_STAMP, "big") + bytes([kind])
    return body + identity.sign(_PRESENCE + recipient + body)


def presence_unpack(recipient, message):
    """The sender's destination, stamp and kind, or None if not to be believed."""
    if len(message) != _SIGNED + _SIGNATURE or message[_SIGNED - 1] not in (HERE, LEAVING):
        return None
    body, signature = message[:_SIGNED], message[_SIGNED:]
    try:
        sender = RNS.Identity(create_keys=False)
        sender.load_public_key(body[:_KEY])
        if not sender.validate(signature, _PRESENCE + recipient + body):
            return None
        return (
            RNS.Destination.hash(sender, APP, ASPECT),
            int.from_bytes(body[_KEY : _KEY + _STAMP], "big"),
            body[-1],
        )
    except Exception:
        return None


# Link payloads, by first byte, as in RMobl's lib/ptt and lib/link.
AUDIO, END, ACCEPT, ASK = 1, 2, 3, 4

# In seconds; the same as RMobl's timing through a server.
HEARTBEAT, SILENT, ASK_AGAIN, ANSWER, ANSWER_AGAIN = 30, 100, 2, 30, 10
AUDIO_GAP, RELOAD_GRACE = 0.5, 5
MAX_PEERS, MAX_OPUS = 20, 399

# Where a link stands.
NONE, WAITING, RINGING, OPEN = "none", "waiting", "ringing", "open"


class Session:
    """RMobl's push-to-talk rules, with no network or audio of its own.

    The plugin is present while a page is open: only then is it announced, can
    it be linked to, and does anyone hear from it. Calls must be serialised.
    """

    def __init__(self, net, page, clock, store):
        self.net, self.page, self.clock, self.store = net, page, clock, store
        self.present = False
        self.closing_at = None
        self.peers = []
        self.heard_at = {}
        self.answered = {}
        self.approved, self.declined = set(), set()
        self.target = self.link = None
        self.stage = NONE
        self.calling = False
        self.talking = self.receiving = False
        self.message = ""
        self.ask_at = self.answer_by = self.beat_at = self.audio_at = 0
        self.told = None

    # From the page.

    def page_opened(self):
        self.closing_at = None
        if not self.present:
            self.present = True
            self.beat_at = self.clock() + HEARTBEAT
            self.net.accept_links(True)
            self.net.announce()
        self.told = None
        self._changed()

    def page_closed(self):
        if self.present:
            self.closing_at = self.clock() + RELOAD_GRACE
            self.talk_end()

    def choose(self, peer):
        """Talk with a peer, linking to it when it can be reached."""
        if not self.present or peer == self.net.destination:
            return
        self.declined.discard(peer)
        self.approved.add(peer)
        # Calling the caller back would only replace the link it opened.
        if peer == self.link and self.stage == RINGING:
            return self.accept()
        if peer == self.target and (self.calling or peer == self.link):
            return
        if self.link is not None or self.calling:
            self._hang_up()
        self.target = peer
        self._call()
        self._changed()

    def accept(self):
        if self.stage != RINGING:
            return
        self.approved.add(self.link)
        self.target = self.link
        self._open()
        self._changed()

    def decline(self):
        if self.stage != RINGING:
            return
        self.declined.add(self.link)
        self._hang_up()
        self.message = "Declined the caller."
        self._changed()

    def always_accept(self):
        if self.stage == RINGING:
            self.store.save(self.store.load() | {self.link.hex()})
            self.accept()

    def end(self):
        self.target = None
        if self.link is not None or self.calling:
            self._hang_up()
            self.message = "Disconnected from the peer."
        self._changed()

    def talk_start(self):
        if self.stage != OPEN or self.receiving:
            return False
        self.talking = True
        self._changed()
        return True

    def audio(self, packet):
        if self.talking and 0 < len(packet) <= MAX_OPUS:
            self.net.send(bytes([AUDIO]) + packet)

    def talk_end(self):
        if self.talking:
            self.talking = False
            self.net.send(bytes([END]))
            self._changed()

    # From the network.

    def peer_announced(self, peer):
        self._heard(peer, joining=True)

    def presence(self, peer, kind):
        if kind == LEAVING:
            self._forget(peer, "disconnected.")
        else:
            self._heard(peer, joining=False)

    def linked(self, peer):
        """A link this side opened is up, and this side identified on it."""
        self.link = self.target = peer
        self.stage = WAITING
        self.calling = False
        self.ask_at = self.clock() + ASK_AGAIN
        self.message = "Waiting for the peer to accept."
        self._changed()

    def incoming(self, peer):
        """A caller has identified on a link it opened."""
        self.link = peer
        self.calling = False
        if not self.present:
            self._hang_up()
        elif peer in self.approved or peer.hex() in self.store.load():
            self.target = peer
            self._open()
        elif peer in self.declined:
            self._hang_up()
        else:
            self.stage = RINGING
            self.answer_by = self.clock() + ANSWER
            self.message = "Accept or decline the caller."
        self._changed()

    def unlinked(self):
        message = {
            RINGING: "The caller hung up.",
            WAITING: "The peer did not accept.",
        }.get(self.stage, "The link to the peer closed.")
        # A link that existed is not reopened by itself, though an attempt
        # that never got one is tried again.
        if self.stage != NONE and self.target == self.link:
            self.target = None
        self._reset()
        self.message = message
        self._changed()

    def payload(self, data):
        if self.link is None or not data:
            return
        if self.link in self.heard_at:
            self.heard_at[self.link] = self.clock()
        kind = data[0]
        if kind == ACCEPT and self.stage == WAITING:
            self._ready()
        elif self.stage != OPEN:
            return
        elif kind == ASK:
            self.net.send(bytes([ACCEPT]))
        elif kind == END:
            self._finish()
        elif kind == AUDIO and len(data) > 1 and not self.talking:
            self.receiving = True
            self.audio_at = self.clock()
            self._changed()
            packet = base64.b64encode(data[1:]).decode()
            self.page.emit({"type": "audio", "packet": packet})
            return
        self._changed()

    def tick(self):
        if not self.present:
            return
        now = self.clock()
        if self.closing_at is not None and now >= self.closing_at:
            return self._leave()
        if self.receiving and now - self.audio_at >= AUDIO_GAP:
            self._finish()
        if self.stage == WAITING and now >= self.ask_at:
            self.ask_at = now + ASK_AGAIN
            self.net.send(bytes([ASK]))
        if self.stage == RINGING and now >= self.answer_by:
            self._hang_up()
            self.message = "Missed a caller."
        if now >= self.beat_at:
            self.beat_at = now + HEARTBEAT
            self._tell_all(HERE)
        for peer in [p for p in self.peers if now - self.heard_at[p] >= SILENT]:
            self._forget(peer, "is no longer reachable.")
        self._changed()

    def close(self):
        """Goes away at once, as when the plugin is stopped."""
        if self.present:
            self._leave()

    def state(self):
        if self.receiving:
            status = "receiving"
        elif self.talking:
            status = "talking"
        elif self.stage == OPEN:
            status = "ready to talk"
        elif self.calling or self.stage != NONE:
            status = "waiting"
        else:
            status = "not connected"
        return {
            "status": status,
            "me": self.net.destination.hex(),
            "peers": [peer.hex() for peer in self.peers],
            "caller": self.link.hex() if self.stage == RINGING else None,
            "linked": self.link.hex() if self.link else None,
            "talking": self.talking,
            "receiving": self.receiving,
            "message": self.message,
        }

    def _changed(self):
        state = self.state()
        if state != self.told:
            self.told = state
            self.page.emit({"type": "state", **state})

    def _call(self):
        self.calling = self.net.call(self.target)
        self.message = (
            "Connecting to peer"
            if self.calling
            else "Waiting for the destination to announce."
        )

    def _open(self):
        self._ready()
        self.net.send(bytes([ACCEPT]))

    def _ready(self):
        self.stage = OPEN
        self.message = "Ready to talk"

    def _finish(self):
        if self.receiving:
            self.receiving = False
            self.page.emit({"type": "end"})

    def _reset(self):
        self._finish()
        self.link = None
        self.stage = NONE
        self.calling = self.talking = False

    def _hang_up(self):
        self.net.hang_up()
        self._reset()

    def _heard(self, peer, joining):
        now = self.clock()
        if peer not in self.peers:
            self.peers.append(peer)
            if len(self.peers) > MAX_PEERS:
                self.heard_at.pop(self.peers.pop(0))
        self.heard_at[peer] = now
        if not self.present:
            return
        if joining and now - self.answered.get(peer, -ANSWER_AGAIN) >= ANSWER_AGAIN:
            self.answered[peer] = now
            self.net.tell(peer, HERE)
        if peer == self.target and not self.calling and peer != self.link:
            self._call()
        self._changed()

    def _forget(self, peer, what):
        if peer in self.peers:
            self.peers.remove(peer)
        self.heard_at.pop(peer, None)
        # So that it is answered when it comes back.
        self.answered.pop(peer, None)
        engaged = peer == self.link or (self.calling and peer == self.target)
        if peer == self.target:
            self.target = None
        if engaged:
            self._hang_up()
            self.message = f"The peer {what} When it returns, choose it to call again."
        self._changed()

    def _tell_all(self, kind):
        for peer in dict.fromkeys(self.peers + ([self.link] if self.link else [])):
            self.net.tell(peer, kind)

    def _leave(self):
        self._tell_all(LEAVING)
        # The network may hold a link this session has not been told of yet.
        self._hang_up()
        self.net.accept_links(False)
        self.present = False
        self.closing_at = self.target = None
        self.approved.clear()
        self.declined.clear()
        self.answered.clear()
        self.message = ""
        self._changed()


def load_identity(folder):
    """The plugin's own identity, made on first use."""
    path = os.path.join(folder, "identity")
    identity = RNS.Identity.from_file(path) if os.path.exists(path) else None
    if identity is None:
        os.makedirs(folder, mode=0o700, exist_ok=True)
        identity = RNS.Identity()
        os.close(os.open(path, os.O_WRONLY | os.O_CREAT, 0o600))
        identity.to_file(path)
    return identity


TICK = 0.25


class RnsNet:
    """What the session needs of Reticulum: announces, messages and one link.

    Reticulum calls back on threads of its own, some while it holds locks, so
    what it reports is queued and handed to the session by one thread, which
    holds the session's lock and also ticks it.
    """

    aspect_filter = "rmobl.ptt"
    receive_path_responses = True
    # How long a caller may take to say who it is.
    identify_within = ANSWER

    def __init__(self, identity):
        self.identity = identity
        self.inbound = RNS.Destination(
            identity, RNS.Destination.IN, RNS.Destination.SINGLE, APP, ASPECT
        )
        self.destination = self.inbound.hash
        # RMobl does not stamp its link requests, which Reticulum 1.6 asks for
        # unless a destination says otherwise. Without this it cannot call.
        self.inbound.set_link_cost(0)
        self.inbound.accepts_links(False)
        self.inbound.set_packet_callback(self._message)
        self.inbound.set_link_established_callback(self._established)
        self.session = None
        self.accepting = False
        self.link = None
        self.identify_by = None
        self.sent_stamp = 0
        self.stamps = {}
        self.work = queue.Queue()
        self.thread = None

    def bind(self, session, lock):
        self.session, self.lock = session, lock
        RNS.Transport.register_announce_handler(self)
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()

    def close(self):
        RNS.Transport.deregister_announce_handler(self)
        self.work.put(None)
        if self.thread:
            self.thread.join(5)
        self.hang_up()
        RNS.Transport.deregister_destination(self.inbound)

    def _run(self):
        next_tick = time.monotonic()
        while True:
            try:
                item = self.work.get(timeout=max(0, next_tick - time.monotonic()))
                if item is None:
                    return
            except queue.Empty:
                item = None
            try:
                with self.lock:
                    if item:
                        item[0](*item[1:])
                    if time.monotonic() >= next_tick:
                        next_tick = time.monotonic() + TICK
                        if self.identify_by and time.monotonic() >= self.identify_by:
                            self.hang_up()
                        self.session.tick()
            except Exception as error:
                RNS.log(f"RMobl PTT: {error}", RNS.LOG_ERROR)

    # What the session asks for.

    def announce(self):
        self.inbound.announce()

    def accept_links(self, flag):
        self.accepting = flag
        self._offer()

    def tell(self, peer, kind):
        identity = self._recall(peer)
        if identity is None:
            return
        outbound = RNS.Destination(
            identity, RNS.Destination.OUT, RNS.Destination.SINGLE, APP, ASPECT
        )
        self.sent_stamp = max(int(time.time() * 1000), self.sent_stamp + 1)
        message = presence_pack(self.identity, peer, self.sent_stamp, kind)
        RNS.Packet(outbound, message, create_receipt=False).send()

    def call(self, peer):
        self.hang_up()
        identity = self._recall(peer)
        if identity is None or not RNS.Transport.has_path(peer):
            RNS.Transport.request_path(peer)
            return False
        outbound = RNS.Destination(
            identity, RNS.Destination.OUT, RNS.Destination.SINGLE, APP, ASPECT
        )
        self.link = RNS.Link(
            outbound,
            established_callback=lambda link: self.work.put((self._answered, link, peer)),
            closed_callback=lambda link: self.work.put((self._closed, link)),
        )
        self._offer()
        return True

    def hang_up(self):
        link, self.link = self.link, None
        self.identify_by = None
        if link is not None:
            link.teardown()
        self._offer()

    def send(self, payload):
        if self.link is not None and self.link.status == RNS.Link.ACTIVE:
            RNS.Packet(self.link, payload, create_receipt=False).send()

    # One link at a time: while there is one, requests go unanswered.
    def _offer(self):
        self.inbound.accepts_links(self.accepting and self.link is None)

    def _recall(self, peer):
        identity = RNS.Identity.recall(peer)
        if identity is None:
            RNS.Transport.request_path(peer)
        return identity

    # What Reticulum reports.

    def received_announce(self, destination_hash, announced_identity, app_data):
        if destination_hash != self.destination:
            self.work.put((self._announced, destination_hash))

    def _announced(self, peer):
        self.session.peer_announced(peer)

    def _message(self, data, packet):
        self.work.put((self._presence, data))

    def _presence(self, data):
        heard = presence_unpack(self.destination, data)
        if heard is None:
            return
        peer, stamp, kind = heard
        if stamp <= self.stamps.get(peer, 0):
            return
        self.stamps[peer] = stamp
        # So that this peer can be answered and called.
        if kind == HERE and not RNS.Transport.has_path(peer):
            RNS.Transport.request_path(peer)
        self.session.presence(peer, kind)

    # Called by Reticulum. The callbacks are set here, at once, since a caller
    # names itself as soon as the link is up.
    def _established(self, link):
        link.set_link_closed_callback(lambda link: self.work.put((self._closed, link)))
        link.set_packet_callback(
            lambda data, packet: self.work.put((self._payload, link, data))
        )
        link.set_remote_identified_callback(
            lambda link, identity: self.work.put((self._identified, link, identity))
        )
        self.work.put((self._accepted, link))

    def _accepted(self, link):
        if link.status == RNS.Link.CLOSED:
            return
        if self.link is not None or not self.accepting:
            link.teardown()
            return
        self.link = link
        self.identify_by = time.monotonic() + self.identify_within
        self._offer()
        # It may have named itself before there was a callback to say so.
        if identity := link.get_remote_identity():
            self._identified(link, identity)

    def _identified(self, link, identity):
        if link is self.link and self.identify_by:
            self.identify_by = None
            self.session.incoming(RNS.Destination.hash(identity, APP, ASPECT))

    def _answered(self, link, peer):
        if link is self.link:
            link.set_packet_callback(
                lambda data, packet: self.work.put((self._payload, link, data))
            )
            link.identify(self.identity)
            self.session.linked(peer)

    def _payload(self, link, data):
        if link is self.link:
            self.session.payload(data)

    def _closed(self, link):
        if link is self.link:
            self.link = self.identify_by = None
            self._offer()
            self.session.unlinked()


PORT = 8765
# The largest request body: far more than the page sends at once.
_BODY = 65536

_ACTIONS = {
    "accept": "accept",
    "decline": "decline",
    "always": "always_accept",
    "end": "end",
    "talk": "talk_start",
    "stop": "talk_end",
}


class Web:
    """The page, served to this device only, and the way to and from it.

    Every address holds a secret, so that other apps and web sites on the
    device cannot use it.
    """

    def __init__(self, session, lock, token, port=PORT):
        self.session, self.lock, self.token, self.port = session, lock, token, port
        self.stream = None
        self.answered = 0
        self.server = None
        self.stopping = False

    @property
    def url(self):
        return f"http://127.0.0.1:{self.port}/{self.token}/"

    # A suspended page keeps its connection, so it is asked to answer. It does
    # so on receiving, which browsers do not slow down as they do timers.
    ping_every, silent_after = 5, 15

    def start(self):
        web = self

        class Handler(_Handler):
            pass

        Handler.web = web
        self.stopping = False
        self.server = ThreadingHTTPServer(("127.0.0.1", self.port), Handler)
        self.server.daemon_threads = True
        self.port = self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def stop(self):
        self.stopping = True
        if self.server:
            self.server.shutdown()
            self.server.server_close()
            self.server = None

    def emit(self, event):
        """Passes an event to the page. The session's lock is held."""
        if self.stream:
            self.stream.put(event)


class _Handler(BaseHTTPRequestHandler):
    web = None

    def log_message(self, *arguments):
        pass

    def reply(self, status, body=b"", kind="text/plain"):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.secret_headers()
        self.end_headers()
        self.wfile.write(body)

    def secret_headers(self):
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")

    def resource(self):
        """What is asked for, or None after refusing."""
        parts = self.path.split("/")
        if len(parts) != 3 or not hmac.compare_digest(
            parts[1].encode(), self.web.token.encode()
        ):
            return self.reply(404)
        own = f"127.0.0.1:{self.web.port}"
        if self.headers.get("Host") != own or self.headers.get("Origin") not in (
            None,
            f"http://{own}",
        ):
            return self.reply(403)
        return parts[2]

    def do_GET(self):
        what = self.resource()
        if what == "":
            self.reply(200, PAGE.encode(), "text/html; charset=utf-8")
        elif what == "events":
            self.events()
        elif what is not None:
            self.reply(404)

    def do_POST(self):
        what = self.resource()
        if what is None:
            return
        try:
            size = int(self.headers.get("Content-Length", 0))
            if not 0 <= size <= _BODY:
                raise ValueError
            body = self.rfile.read(size)
            if what == "action":
                ok = self.action(json.loads(body))
                self.reply(200, json.dumps({"ok": ok}).encode(), "application/json")
            elif what == "alive":
                self.web.answered = time.monotonic()
                self.reply(200)
            elif what == "audio":
                packets = self.packets(body)
                with self.web.lock:
                    for packet in packets:
                        self.web.session.audio(packet)
                self.reply(200)
            else:
                self.reply(404)
        except (ValueError, KeyError, TypeError):
            self.reply(400)

    def action(self, request):
        do = request["do"]
        if do == "choose":
            peer = bytes.fromhex(request["peer"])
            if len(peer) != 16:
                raise ValueError
            with self.web.lock:
                self.web.session.choose(peer)
            return False
        method = _ACTIONS[do]
        with self.web.lock:
            return bool(getattr(self.web.session, method)())

    @staticmethod
    def packets(body):
        packets, at = [], 0
        while at < len(body):
            end = at + 2 + int.from_bytes(body[at : at + 2], "big")
            if at + 2 > len(body) or end > len(body):
                raise ValueError
            packets.append(body[at + 2 : end])
            at = end
        return packets

    def events(self):
        web, events = self.web, queue.Queue()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.secret_headers()
        self.end_headers()
        with web.lock:
            old, web.stream = web.stream, events
            web.answered = time.monotonic()
            events.put({"type": "state", **web.session.state()})
            if old:
                old.put({"type": "taken"})
            else:
                web.session.page_opened()
        try:
            self.follow(events)
        except OSError:
            pass
        finally:
            with web.lock:
                if web.stream is events:
                    web.stream = None
                    web.session.page_closed()

    def follow(self, events):
        pinged = time.monotonic()
        while not self.web.stopping:
            now = time.monotonic()
            if now - self.web.answered >= self.web.silent_after:
                return
            if now - pinged >= self.web.ping_every:
                pinged = now
                self.wfile.write(b'data: {"type": "ping"}\n\n')
            try:
                event = events.get(timeout=min(0.25, self.web.ping_every))
            except queue.Empty:
                # A page that has gone makes its connection readable, at its end.
                if select.select([self.connection], [], [], 0)[0]:
                    if not self.connection.recv(1024):
                        return
                continue
            self.wfile.write(b"data: " + json.dumps(event).encode() + b"\n\n")
            if event["type"] == "taken":
                return


PAGE = r"""<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>RMobl push-to-talk</title>
<link rel="icon" href="data:,">
<style>
  body { font-family: sans-serif; max-width: 30em; margin: 0 auto; padding: 1em;
         background: #fff; color: #111; }
  button, input { font-size: 1em; padding: .6em; margin: .2em 0; }
  code { word-break: break-all; }
  #status { font-size: 1.6em; }
  #talk { width: 100%; height: 30vh; font-size: 2em; touch-action: none;
          user-select: none; -webkit-user-select: none; }
  #talk.on { background: #b00020; color: #fff; }
  #caller { border: 2px solid #111; padding: .5em; }
  input { width: 100%; box-sizing: border-box; }
  @media (prefers-color-scheme: dark) {
    body { background: #111; color: #eee; }
    #caller { border-color: #eee; }
  }
</style>
<body>
<p id="status">Connecting to the plugin</p>
<p id="message" role="status"></p>
<p id="problem" role="alert"></p>
<button id="allow">Allow microphone</button>
<div id="caller" hidden>
  <p>Call from <code id="who"></code></p>
  <button data-do="accept">Accept</button>
  <button data-do="decline">Decline</button>
  <button data-do="always">Always accept</button>
</div>
<button id="talk" disabled>Hold to talk</button>
<button data-do="end" id="end" hidden>End</button>
<h2>People</h2>
<div id="people"></div>
<form id="enter">
  <input id="peer" placeholder="Destination, 32 characters" autocomplete="off"
         pattern="[0-9a-fA-F]{32}" required>
  <button>Talk with this destination</button>
</form>
<p>Your destination: <code id="me"></code></p>
<script>
"use strict";
const $ = id => document.getElementById(id);
const problem = text => { $("problem").textContent = text; };
const audioWorks = "AudioEncoder" in window && "AudioDecoder" in window &&
  "AudioWorkletNode" in window;
const encoding = { codec: "opus", sampleRate: 48000, numberOfChannels: 1,
  bitrate: 16000, opus: { frameDuration: 20000 } };

// Requests go one after another, so that audio stays in order.
let queued = Promise.resolve();
function post(what, body) {
  const sent = queued.then(() => fetch(what, { method: "POST", body }))
    .then(r => r.ok ? r : Promise.reject(new Error("The plugin refused a request.")));
  queued = sent.catch(e => problem(e.message));
  return sent;
}
const act = (name, peer) =>
  post("action", JSON.stringify({ do: name, peer })).then(r => r.json());

let context, tapReady, allowed = false;
function audio() {
  if (!context) {
    context = new AudioContext({ sampleRate: 48000 });
    const tap = "registerProcessor('tap', class extends AudioWorkletProcessor {" +
      "process(i) { if (i[0][0]) this.port.postMessage(i[0][0].slice()); return true } })";
    tapReady = context.audioWorklet.addModule(
      URL.createObjectURL(new Blob([tap], { type: "text/javascript" })));
  }
  context.resume();
  if ($("problem").textContent === "Tap the page to hear.") problem("");
}
const microphone = () =>
  navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1 } });
const release = stream => stream.getTracks().forEach(t => t.stop());

function granted() {
  allowed = true;
  $("allow").hidden = true;
}
// Asked for before: the browser does not ask again, so nor does the page.
if (navigator.permissions) {
  navigator.permissions.query({ name: "microphone" })
    .then(permission => { if (permission.state === "granted") granted(); })
    .catch(() => {});
}

async function allow() {
  audio();
  try {
    release(await microphone());
    granted();
    problem("Microphone allowed. Hold to talk.");
  } catch (e) {
    problem("The microphone was refused. You can listen but not talk.");
  }
}

// Talking. The microphone is open only while the button is held.
let current = null;  // the press under way, while the button is held

async function startTalking() {
  if (current) return;
  audio();
  if (!allowed) return allow();
  const press = current = { packets: [] };
  problem("");
  try {
    if (!(await act("talk")).ok) return;
    // Released while waiting: the microphone is not to be opened at all.
    if (current !== press) return finish(press);
    press.stream = await microphone();
    await tapReady;
    if (current !== press) return finish(press);
    press.encoder = new AudioEncoder({
      output: chunk => {
        const packet = new Uint8Array(chunk.byteLength);
        chunk.copyTo(packet);
        press.packets.push(packet);
        if (press.packets.length >= 3) flush(press);
      },
      error: e => problem("Could not encode: " + e.message),
    });
    press.encoder.configure(encoding);
    press.source = context.createMediaStreamSource(press.stream);
    press.tap = new AudioWorkletNode(context, "tap");
    let time = 0;
    press.tap.port.onmessage = e => {
      if (press.encoder.state !== "configured") return;
      const data = new AudioData({ format: "f32", sampleRate: context.sampleRate,
        numberOfFrames: e.data.length, numberOfChannels: 1, timestamp: time,
        data: e.data });
      time += e.data.length / context.sampleRate * 1e6;
      press.encoder.encode(data);
      data.close();
    };
    press.source.connect(press.tap);
    press.tap.connect(context.destination);
    $("talk").classList.add("on");
  } catch (e) {
    problem("Could not talk: " + e.message);
    if (current === press) current = null;
    finish(press);
  }
}

function flush(press) {
  if (!press.packets.length) return;
  const parts = press.packets.flatMap(p =>
    [new Uint8Array([p.length >> 8, p.length & 255]), p]);
  press.packets = [];
  post("audio", new Blob(parts)).catch(() => {});
}

async function finish(press) {
  if (press.source) press.source.disconnect();
  if (press.stream) release(press.stream);
  if (press.encoder && press.encoder.state === "configured") {
    await press.encoder.flush().catch(() => {});
    press.encoder.close();
  }
  flush(press);
  // Not if the button is down again: that would stop the new press.
  if (!current) act("stop").catch(() => {});
}

function stopTalking() {
  const press = current;
  current = null;
  $("talk").classList.remove("on");
  // One still opening the microphone finishes itself.
  if (press && press.tap) finish(press);
}

// Listening.
let decoder = null, playAt = 0, heardTime = 0;

const touch = "Tap the page to hear.";
function hear(packet) {
  // A browser lets a page make sound only once it has been touched.
  if (!context || context.state !== "running") return problem(touch);
  if (!decoder || decoder.state !== "configured") {
    decoder = new AudioDecoder({
      output: data => {
        const samples = new Float32Array(data.numberOfFrames);
        data.copyTo(samples, { planeIndex: 0, format: "f32-planar" });
        const buffer = context.createBuffer(1, samples.length, data.sampleRate);
        buffer.copyToChannel(samples, 0);
        data.close();
        const source = context.createBufferSource();
        source.buffer = buffer;
        source.connect(context.destination);
        // A little held back, so that uneven arrival does not break it up.
        if (playAt < context.currentTime) playAt = context.currentTime + 0.12;
        source.start(playAt);
        playAt += buffer.duration;
      },
      error: e => problem("Could not play: " + e.message),
    });
    decoder.configure({ codec: "opus", sampleRate: 48000, numberOfChannels: 1 });
  }
  const bytes = Uint8Array.from(atob(packet), c => c.charCodeAt(0));
  decoder.decode(new EncodedAudioChunk({ type: "key", timestamp: heardTime, data: bytes }));
  heardTime += 20000;
}

function endHearing() {
  if (decoder && decoder.state === "configured") decoder.flush().catch(() => {});
}

// What the plugin says.
const words = { "not connected": "Not connected", waiting: "Waiting",
  "ready to talk": "Ready to talk", talking: "Talking", receiving: "Receiving" };

function show(state) {
  $("status").textContent = words[state.status] || state.status;
  $("message").textContent = state.message || "";
  $("me").textContent = state.me || "";
  $("caller").hidden = !state.caller;
  $("who").textContent = state.caller || "";
  $("end").hidden = !state.linked && state.status !== "waiting";
  $("talk").disabled = !audioWorks ||
    !(state.status === "ready to talk" || state.status === "talking");
  if ($("talk").disabled && current) stopTalking();
  $("people").replaceChildren(...(state.peers || []).map(peer => {
    const button = document.createElement("button");
    button.textContent = peer;
    button.onclick = () => { audio(); act("choose", peer); };
    return button;
  }));
}

const events = new EventSource("events");
events.onmessage = e => {
  const event = JSON.parse(e.data);
  if (event.type === "state") show(event);
  else if (event.type === "ping") fetch("alive", { method: "POST" }).catch(() => {});
  else if (event.type === "audio") hear(event.packet);
  else if (event.type === "end") endHearing();
  else if (event.type === "taken") {
    events.close();
    stopTalking();
    $("status").textContent = "Opened in another page";
    $("talk").disabled = true;
  }
};
events.onerror = () => {
  $("status").textContent = "Lost the plugin";
  $("talk").disabled = true;
  stopTalking();
};

document.querySelectorAll("button[data-do]").forEach(button => {
  button.onclick = () => { audio(); act(button.dataset.do); };
});
$("enter").onsubmit = e => {
  e.preventDefault();
  audio();
  act("choose", $("peer").value.toLowerCase());
};
$("allow").onclick = allow;
const talk = $("talk");
talk.onpointerdown = e => {
  e.preventDefault();
  talk.setPointerCapture(e.pointerId);
  startTalking();
};
talk.onpointerup = talk.onpointercancel = talk.onlostpointercapture = stopTalking;
talk.onkeydown = e => { if (e.key === " " && !e.repeat) { e.preventDefault(); startTalking(); } };
talk.onkeyup = e => { if (e.key === " ") stopTalking(); };
talk.oncontextmenu = e => e.preventDefault();
// Focus moving away takes the key's release with it.
talk.onblur = stopTalking;
document.addEventListener("pointerdown", audio);
window.onblur = stopTalking;
if (!audioWorks) {
  $("allow").hidden = true;
  problem("This browser cannot handle the audio. Use a current Chrome.");
}
</script>
</body>
</html>
"""


class AcceptList:
    """The destinations that are accepted without asking, kept in a file."""

    def __init__(self, path):
        self.path = path

    def load(self):
        try:
            with open(self.path) as file:
                return set(json.load(file))
        except (OSError, ValueError, TypeError):
            return set()

    def save(self, peers):
        with open(self.path, "w") as file:
            json.dump(sorted(peers), file)


def load_secret(folder):
    """What the page's address holds, made on first use."""
    path = os.path.join(folder, "secret")
    try:
        with open(path) as file:
            if secret := file.read().strip():
                return secret
    except OSError:
        pass
    secret = secrets.token_urlsafe(32)
    with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as file:
        file.write(secret)
    return secret


class RmoblPttPlugin(SidebandServicePlugin):
    service_name = "rmobl_ptt"
    port = PORT
    # Android's notification for the page.
    _NOTIFICATION = 8765

    def start(self):
        self.web = self.net = self.session = None
        try:
            # Kept with Reticulum's own, which on Android is private to
            # Sideband, unlike the plugin folder.
            folder = os.path.join(RNS.Reticulum.storagepath, "rmobl_ptt")
            identity = load_identity(folder)
            lock = threading.RLock()
            web = Web(None, lock, load_secret(folder), self.port)
            web.start()
            self.web = web
            self.net = RnsNet(identity)
            self.session = web.session = Session(
                self.net, web, time.monotonic, AcceptList(os.path.join(folder, "accept.json"))
            )
            self.net.bind(self.session, lock)
            RNS.log(f"RMobl PTT: open {web.url}")
            self.open_page(web.url)
        except Exception as error:
            RNS.log(f"RMobl PTT could not start: {error}", RNS.LOG_ERROR)
            self.notify(f"Could not start: {error}")
            self._close()
        super().start()

    def stop(self):
        self._close()
        if RNS.vendor.platformutils.is_android():
            self._cancel_notification()
        super().stop()

    def _close(self):
        if self.session:
            with self.net.lock:
                self.session.close()
        if self.web:
            self.web.stop()
        if self.net:
            self.net.close()
        self.web = self.net = self.session = None

    def open_page(self, url):
        if RNS.vendor.platformutils.is_android():
            self.notify("Tap to open the talk page.", url)
        else:
            webbrowser.open(url)

    def notify(self, text, url=None):
        """Says something in an Android notification; tapping it opens url.

        A link needs no code here to be opened, unlike a notification button.
        """
        if not RNS.vendor.platformutils.is_android():
            return
        try:
            from jnius import autoclass

            String = autoclass("java.lang.String")
            NotificationManager = autoclass("android.app.NotificationManager")
            service = autoclass("org.kivy.android.PythonService").mService
            manager = self._manager(service)
            manager.createNotificationChannel(
                autoclass("android.app.NotificationChannel")(
                    "rmobl_ptt",
                    String("RMobl push-to-talk"),
                    NotificationManager.IMPORTANCE_DEFAULT,
                )
            )
            builder = autoclass("android.app.Notification$Builder")(service, "rmobl_ptt")
            builder.setContentTitle(String("RMobl push-to-talk"))
            builder.setContentText(String(text))
            builder.setSmallIcon(service.getApplicationInfo().icon)
            if url:
                Intent = autoclass("android.content.Intent")
                PendingIntent = autoclass("android.app.PendingIntent")
                intent = Intent(Intent.ACTION_VIEW, autoclass("android.net.Uri").parse(url))
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                builder.setContentIntent(
                    PendingIntent.getActivity(
                        service,
                        0,
                        intent,
                        PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT,
                    )
                )
            manager.notify(self._NOTIFICATION, builder.build())
        except Exception as error:
            RNS.log(f"RMobl PTT could not notify: {error}", RNS.LOG_ERROR)

    @staticmethod
    def _manager(service):
        from jnius import autoclass, cast

        Context = autoclass("android.content.Context")
        return cast(
            "android.app.NotificationManager",
            service.getSystemService(Context.NOTIFICATION_SERVICE),
        )

    def _cancel_notification(self):
        try:
            from jnius import autoclass

            service = autoclass("org.kivy.android.PythonService").mService
            self._manager(service).cancel(self._NOTIFICATION)
        except Exception as error:
            RNS.log(f"RMobl PTT: {error}", RNS.LOG_ERROR)


plugin_class = RmoblPttPlugin
