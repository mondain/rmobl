import base64

import pytest

A, B = bytes([0xA]) * 16, bytes([0xB]) * 16


class Net:
    destination = bytes([0xEE]) * 16

    def __init__(self):
        self.calls = []
        self.known = True

    def announce(self):
        self.calls.append(("announce",))

    def tell(self, peer, kind):
        self.calls.append(("tell", peer, kind))

    def call(self, peer):
        self.calls.append(("call", peer))
        return self.known

    def hang_up(self):
        self.calls.append(("hang_up",))

    def send(self, payload):
        self.calls.append(("send", payload))

    def accept_links(self, flag):
        self.calls.append(("accept_links", flag))

    def of(self, name):
        return [c[1:] for c in self.calls if c[0] == name]


class Page:
    def __init__(self):
        self.events = []

    def emit(self, event):
        self.events.append(event)

    def of(self, kind):
        return [e for e in self.events if e["type"] == kind]


class Store:
    def __init__(self, peers=()):
        self.peers = set(peers)

    def load(self):
        return set(self.peers)

    def save(self, peers):
        self.peers = set(peers)


class Rig:
    def __init__(self, plugin, store=None, opened=True):
        self.now = 1000.0
        self.net, self.page, self.store = Net(), Page(), store or Store()
        self.session = plugin.Session(self.net, self.page, lambda: self.now, self.store)
        if opened:
            self.session.page_opened()

    def wait(self, seconds, step=0.1):
        for _ in range(round(seconds / step)):
            self.now += step
            self.session.tick()

    def clear(self):
        self.net.calls.clear()
        self.page.events.clear()

    def open_incoming(self, peer=A):
        self.session.incoming(peer)
        self.session.accept()
        self.clear()


@pytest.fixture
def rig(plugin):
    return Rig(plugin)


def test_not_present_before_the_page(plugin):
    rig = Rig(plugin, opened=False)
    rig.session.peer_announced(A)
    rig.session.incoming(A)
    assert rig.net.of("announce") == [] and rig.net.of("tell") == []
    assert rig.net.of("accept_links") == []
    assert rig.net.of("send") == []
    assert rig.session.state()["status"] == "not connected"


def test_page_opening_announces(rig):
    assert rig.net.of("announce") == [()]
    assert rig.net.of("accept_links") == [(True,)]


def test_leaving_after_the_page_has_been_closed_5_s(rig):
    rig.session.peer_announced(A)
    rig.open_incoming()
    rig.session.page_closed()
    rig.wait(4.8)
    assert rig.net.calls == []
    rig.wait(0.4)
    assert (A, 2) in rig.net.of("tell")
    assert rig.net.of("hang_up") == [()]
    assert rig.net.of("accept_links") == [(False,)]


def test_reopening_within_5_s_keeps_the_link(rig):
    rig.open_incoming()
    rig.session.page_closed()
    rig.wait(3)
    rig.session.page_opened()
    rig.wait(10)
    assert rig.net.of("hang_up") == []
    assert rig.session.talk_start()


def test_a_joining_peer_is_answered_once_in_10_s(rig):
    rig.clear()
    rig.session.peer_announced(A)
    rig.wait(9)
    rig.session.peer_announced(A)
    assert rig.net.of("tell") == [(A, 1)]
    rig.wait(2)
    rig.session.peer_announced(A)
    assert rig.net.of("tell") == [(A, 1), (A, 1)]


def test_heartbeat_every_30_s(rig):
    rig.session.presence(A, 1)
    rig.clear()
    rig.wait(61)
    assert rig.net.of("tell") == [(A, 1), (A, 1)]


def test_a_silent_peer_is_dropped_and_its_link_ended(rig):
    rig.session.presence(A, 1)
    rig.open_incoming()
    rig.wait(99)
    assert rig.session.state()["peers"] == [A.hex()]
    rig.wait(2)
    assert rig.session.state()["peers"] == []
    assert rig.net.of("hang_up") == [()]
    assert rig.session.state()["linked"] is None


def test_link_packets_count_as_hearing_the_peer(rig):
    rig.session.presence(A, 1)
    rig.open_incoming()
    for _ in range(3):
        rig.wait(60)
        rig.session.payload(bytes([2]))
    assert rig.session.state()["linked"] == A.hex()


def test_a_leaving_peer_is_dropped_and_its_link_ended(rig):
    rig.session.presence(A, 1)
    rig.open_incoming()
    rig.session.presence(A, 2)
    assert rig.session.state()["peers"] == []
    assert rig.net.of("hang_up") == [()]


def test_an_unknown_caller_waits_for_accept(rig):
    rig.clear()
    rig.session.incoming(A)
    assert rig.session.state()["caller"] == A.hex()
    assert rig.net.of("send") == []
    rig.session.accept()
    assert rig.net.of("send") == [(bytes([3]),)]
    assert rig.session.state()["status"] == "ready to talk"


def test_a_caller_not_answered_in_30_s_is_hung_up(rig):
    rig.clear()
    rig.session.incoming(A)
    rig.wait(29)
    assert rig.net.of("hang_up") == []
    rig.wait(2)
    assert rig.net.of("hang_up") == [()]
    assert rig.net.of("send") == []


def test_a_declined_caller_is_refused_until_chosen(rig):
    rig.session.incoming(A)
    rig.session.decline()
    rig.clear()
    rig.session.incoming(A)
    assert rig.net.of("hang_up") == [()]
    assert rig.session.state()["caller"] is None
    rig.session.choose(A)
    rig.session.incoming(A)
    assert rig.net.of("send") == [(bytes([3]),)]


def test_always_accept_is_saved(plugin):
    store = Store()
    first = Rig(plugin, store)
    first.session.incoming(A)
    first.session.always_accept()
    assert store.peers == {A.hex()}
    again = Rig(plugin, store)
    again.clear()
    again.session.incoming(A)
    assert again.net.of("send") == [(bytes([3]),)]


def test_choosing_calls_and_asks_until_accepted(rig):
    rig.session.presence(A, 1)
    rig.clear()
    rig.session.choose(A)
    assert rig.net.of("call") == [(A,)]
    assert rig.session.state()["status"] == "waiting"
    rig.session.linked(A)
    rig.wait(4.5)
    assert rig.net.of("send") == [(bytes([4]),)] * 2
    rig.session.payload(bytes([3]))
    assert rig.session.state()["status"] == "ready to talk"
    rig.wait(5)
    assert len(rig.net.of("send")) == 2


def test_choosing_an_unheard_peer_calls_when_heard(rig):
    rig.net.known = False
    rig.session.choose(A)
    rig.net.known = True
    rig.clear()
    rig.session.peer_announced(A)
    assert rig.net.of("call") == [(A,)]


def test_a_refused_call_is_not_repeated(rig):
    rig.session.choose(A)
    rig.session.linked(A)
    rig.session.unlinked()
    rig.clear()
    rig.session.presence(A, 1)
    assert rig.net.of("call") == []
    assert rig.session.state()["message"] == "The peer did not accept."


def test_ask_is_answered_only_once_accepted(rig):
    rig.session.incoming(A)
    rig.clear()
    rig.session.payload(bytes([4]))
    assert rig.net.of("send") == []
    rig.session.accept()
    rig.session.payload(bytes([4]))
    assert rig.net.of("send") == [(bytes([3]),)] * 2


def test_no_audio_before_acceptance(rig):
    rig.session.incoming(A)
    rig.session.payload(b"\x01opus")
    assert rig.page.of("audio") == []
    assert not rig.session.talk_start()
    rig.session.accept()
    rig.session.payload(b"\x01opus")
    assert rig.page.of("audio") == [
        {"type": "audio", "packet": base64.b64encode(b"opus").decode()}
    ]


def test_a_caller_waiting_to_be_accepted_hears_nothing_from_us(rig):
    rig.session.choose(A)
    rig.session.linked(A)
    assert not rig.session.talk_start()
    rig.session.payload(b"\x01opus")
    assert rig.page.of("audio") == []


@pytest.mark.parametrize("ending", ["end marker", "silence"])
def test_a_transmission_ends(rig, ending):
    rig.open_incoming()
    rig.session.payload(b"\x01opus")
    assert rig.session.state()["status"] == "receiving"
    if ending == "silence":
        rig.wait(0.7)
    else:
        rig.session.payload(bytes([2]))
    assert rig.page.of("end") == [{"type": "end"}]
    assert rig.session.state()["status"] == "ready to talk"


def test_talking(rig):
    rig.open_incoming()
    rig.session.audio(b"early")
    assert rig.session.talk_start()
    rig.session.audio(b"opus")
    rig.session.audio(b"x" * 399)
    rig.session.audio(b"x" * 400)
    rig.session.audio(b"")
    rig.session.payload(b"\x01theirs")
    assert rig.page.of("audio") == []
    rig.session.talk_end()
    rig.session.audio(b"late")
    assert rig.net.of("send") == [
        (b"\x01opus",),
        (b"\x01" + b"x" * 399,),
        (bytes([2]),),
    ]


def test_cannot_talk_while_receiving(rig):
    rig.open_incoming()
    rig.session.payload(b"\x01opus")
    assert not rig.session.talk_start()


def test_call_signalling_is_ignored(rig):
    rig.open_incoming()
    for kind in range(6, 12):
        rig.session.payload(bytes([kind, 1, 2]))
    assert rig.net.calls == [] and rig.page.events == []


def test_end_closes_the_link_and_does_not_call_back(rig):
    rig.session.choose(A)
    rig.session.linked(A)
    rig.clear()
    rig.session.end()
    rig.session.presence(A, 1)
    assert rig.net.of("hang_up") == [()]
    assert rig.net.of("call") == []
    assert rig.session.state()["linked"] is None


def test_the_page_is_told_of_changes(rig):
    rig.session.incoming(A)
    assert rig.page.of("state")[-1] == {"type": "state", **rig.session.state()}
    assert rig.session.state()["me"] == Net.destination.hex()


def test_leaving_hangs_up_whatever_the_network_still_holds(rig):
    rig.clear()
    rig.session.close()
    assert rig.net.of("hang_up") == [()]
