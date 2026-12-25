"""The plugin against RMobl's own push-to-talk code, over TCP on this computer."""

import base64
import os
import queue
import threading
import time

import pytest

import cpeer

LIBRARY = os.environ.get("RMOBL_PTT_LIB")
pytestmark = pytest.mark.skipif(not LIBRARY, reason="RMOBL_PTT_LIB is not set")


class Page:
    def __init__(self):
        self.events = queue.Queue()

    def emit(self, event):
        self.events.put(event)

    def wait(self, kind, check=lambda e: True, timeout=15):
        end = time.monotonic() + timeout
        while (left := end - time.monotonic()) > 0:
            try:
                event = self.events.get(timeout=left)
            except queue.Empty:
                break
            if event["type"] == kind and check(event):
                return event
        raise AssertionError(f"no {kind} event")


class Store:
    def load(self):
        return set()

    def save(self, peers):
        pass


class Plugin:
    def __init__(self, plugin, folder):
        self.lock = threading.RLock()
        self.page = Page()
        self.net = plugin.RnsNet(plugin.load_identity(str(folder)))
        self.session = plugin.Session(self.net, self.page, time.monotonic, Store())
        self.net.bind(self.session, self.lock)
        self.destination = self.net.destination
        self.do(self.session.page_opened)

    def do(self, function, *arguments):
        with self.lock:
            return function(*arguments)

    def until(self, check):
        return self.page.wait("state", check)

    def close(self):
        self.net.close()


@pytest.fixture(scope="module")
def rig(plugin, reticulum, tmp_path_factory):
    under_test = Plugin(plugin, tmp_path_factory.mktemp("plugin"))
    peers = [cpeer.CPeer(LIBRARY, reticulum), cpeer.CPeer(LIBRARY, reticulum)]
    time.sleep(1)
    yield under_test, *peers
    for peer in peers:
        peer.close()
    under_test.close()


def announced(under_test, peer):
    """The C peer hears the plugin, and the plugin hears the C peer."""
    under_test.do(under_test.net.announce)
    assert peer.wait(cpeer.PEER, 30, under_test.destination)
    assert peer.announce()
    under_test.until(lambda s: peer.destination.hex() in s["peers"])


def test_each_hears_the_others_announce_and_presence(rig):
    under_test, peer, _ = rig
    announced(under_test, peer)
    # The plugin answers an announce with "here".
    assert peer.wait(cpeer.PEER_HERE, 15, under_test.destination)
    assert peer.tell(under_test.destination, 2)
    under_test.until(lambda s: peer.destination.hex() not in s["peers"])


def test_rmobl_calls_and_both_talk(rig):
    under_test, peer, _ = rig
    announced(under_test, peer)
    assert peer.call(under_test.destination)
    assert peer.wait(cpeer.LINKED) == under_test.destination
    under_test.until(lambda s: s["caller"] == peer.destination.hex())
    under_test.do(under_test.session.accept)
    assert peer.wait(cpeer.PAYLOAD) == bytes([3])

    assert peer.send(b"\x01from rmobl")
    event = under_test.page.wait("audio")
    assert base64.b64decode(event["packet"]) == b"from rmobl"
    assert peer.send(bytes([2]))
    under_test.page.wait("end")

    assert under_test.do(under_test.session.talk_start)
    under_test.do(under_test.session.audio, b"to rmobl")
    assert peer.wait(cpeer.PAYLOAD) == b"\x01to rmobl"
    under_test.do(under_test.session.talk_end)
    assert peer.wait(cpeer.PAYLOAD) == bytes([2])


def test_a_second_caller_gets_no_answer(rig):
    under_test, peer, second = rig
    announced(under_test, second)
    assert second.call(under_test.destination)
    assert second.wait(cpeer.LINKED, 5) is None
    assert peer.send(b"\x01still here")
    under_test.page.wait("audio")
    second.hang_up()


def test_the_plugin_calls_rmobl_after_hanging_up(rig):
    under_test, peer, _ = rig
    under_test.do(under_test.session.end)
    assert peer.wait(cpeer.UNLINKED) is not None
    under_test.do(under_test.session.choose, peer.destination)
    assert peer.wait(cpeer.INCOMING) == under_test.destination
    assert peer.send(bytes([3]))
    under_test.until(lambda s: s["status"] == "ready to talk")
    assert under_test.do(under_test.session.talk_start)
    under_test.do(under_test.session.audio, b"again")
    assert peer.wait(cpeer.PAYLOAD, match=b"\x01again")
    under_test.do(under_test.session.talk_end)
    assert peer.hang_up()
    under_test.until(lambda s: s["linked"] is None)


def test_a_call_is_not_lost_while_the_plugin_is_busy(rig):
    under_test, peer, _ = rig
    under_test.do(under_test.session.end)
    peer.hang_up()
    time.sleep(2)
    while not under_test.page.events.empty():
        under_test.page.events.get()
    # RMobl identifies at once, before a busy plugin has looked at the link.
    with under_test.lock:
        assert peer.call(under_test.destination)
        assert peer.wait(cpeer.LINKED, 20) == under_test.destination
        time.sleep(2)
    # Already accepted, or waiting to be: either way the caller is known.
    under_test.until(lambda s: s["linked"] == peer.destination.hex())
    under_test.do(under_test.session.end)


class SilentLink:
    """A link whose caller never says who they are."""

    status = None

    def __init__(self):
        self.torn = False

    def teardown(self):
        self.torn = True

    def get_remote_identity(self):
        return None

    def set_link_closed_callback(self, callback):
        pass

    set_packet_callback = set_remote_identified_callback = set_link_closed_callback


def test_a_caller_that_never_identifies_is_dropped(rig):
    under_test = rig[0]
    net = under_test.net
    link = SilentLink()
    kept, net.identify_within = net.identify_within, 0.5
    under_test.do(net._established, link)
    end = time.monotonic() + 5
    while not link.torn:
        assert time.monotonic() < end
        time.sleep(0.1)
    assert net.link is None
    net.identify_within = kept


def test_the_identity_is_kept(plugin, tmp_path):
    first = plugin.load_identity(str(tmp_path))
    assert plugin.load_identity(str(tmp_path)).hash == first.hash
    assert (tmp_path / "identity").stat().st_mode & 0o077 == 0
