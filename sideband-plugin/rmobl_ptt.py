# RMobl push-to-talk for Sideband. A service plugin that speaks RMobl's own
# push-to-talk protocol over Reticulum and serves a page to talk from.
#
# Licensed under CC BY-NC-SA 4.0; see LICENSE beside this file. The rest of the
# RMobl repository is MIT licensed.

import base64
import os
import queue
import threading
import time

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
        if self.link is not None or self.calling:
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
        self.inbound.set_link_established_callback(
            lambda link: self.work.put((self._accepted, link))
        )
        self.session = None
        self.accepting = False
        self.link = None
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

    def _accepted(self, link):
        if self.link is not None or not self.accepting:
            link.teardown()
            return
        self.link = link
        self._offer()
        link.set_link_closed_callback(lambda link: self.work.put((self._closed, link)))
        link.set_packet_callback(
            lambda data, packet: self.work.put((self._payload, link, data))
        )
        link.set_remote_identified_callback(
            lambda link, identity: self.work.put((self._identified, link, identity))
        )

    def _identified(self, link, identity):
        if link is self.link:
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
            self.link = None
            self._offer()
            self.session.unlinked()
