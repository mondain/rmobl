import http.client
import json
import socket
import threading
import time

import pytest

TOKEN = "s3cret"
PEER = "ab" * 16


class Session:
    def __init__(self):
        self.calls = []

    def state(self):
        return {"status": "not connected"}

    def __getattr__(self, name):
        def call(*arguments):
            self.calls.append((name, *arguments))
            return name == "talk_start"

        return call


@pytest.fixture
def web(plugin):
    server = plugin.Web(Session(), threading.RLock(), TOKEN, port=0)
    server.start()
    yield server
    server.stop()


def request(web, method, path, body=None, **headers):
    connection = http.client.HTTPConnection("127.0.0.1", web.port, timeout=5)
    connection.request(method, path, body, headers)
    response = connection.getresponse()
    return response.status, response.read()


def post(web, what, body, **headers):
    return request(web, "POST", f"/{TOKEN}/{what}", body, **headers)


def action(web, **fields):
    return post(web, "action", json.dumps(fields))


class Events:
    def __init__(self, web):
        self.socket = socket.create_connection(("127.0.0.1", web.port), 5)
        self.socket.sendall(
            f"GET /{TOKEN}/events HTTP/1.1\r\nHost: 127.0.0.1:{web.port}\r\n\r\n".encode()
        )
        self.lines = self.socket.makefile("rb")

    def next(self):
        while line := self.lines.readline():
            if line.startswith(b"data: "):
                return json.loads(line[6:])
        return None

    def close(self):
        self.lines.close()
        self.socket.close()


def wait_for(check):
    end = time.monotonic() + 10
    while not check():
        assert time.monotonic() < end
        time.sleep(0.05)


def test_the_page_needs_the_secret(web):
    status, body = request(web, "GET", f"/{TOKEN}/")
    assert status == 200 and b"Hold to talk" in body
    assert web.url == f"http://127.0.0.1:{web.port}/{TOKEN}/"
    for path in ("/", "/wrong/", "/wrong/events"):
        assert request(web, "GET", path)[0] == 404
    assert request(web, "POST", "/wrong/action", '{"do":"end"}')[0] == 404
    assert web.session.calls == []


@pytest.mark.parametrize(
    "headers", [{"Host": "evil.example"}, {"Origin": "http://evil.example"}]
)
def test_foreign_requests_are_refused(web, headers):
    assert request(web, "GET", f"/{TOKEN}/", **headers)[0] == 403
    assert post(web, "action", '{"do":"accept"}', **headers)[0] == 403
    assert web.session.calls == []


def test_the_pages_own_origin_is_accepted(web):
    origin = f"http://127.0.0.1:{web.port}"
    assert post(web, "action", '{"do":"accept"}', Origin=origin)[0] == 200


def test_events_start_with_the_state(web):
    events = Events(web)
    assert events.next() == {"type": "state", "status": "not connected"}
    wait_for(lambda: ("page_opened",) in web.session.calls)
    web.emit({"type": "end"})
    assert events.next() == {"type": "end"}
    events.close()


def test_a_page_that_stops_answering_is_closed(web):
    web.ping_every, web.silent_after = 0.2, 1
    events = Events(web)
    events.next()
    assert events.next() == {"type": "ping"}
    wait_for(lambda: ("page_closed",) in web.session.calls)
    events.close()


def test_a_page_that_answers_is_kept(web):
    web.ping_every, web.silent_after = 0.2, 1
    events = Events(web)
    events.next()
    for _ in range(12):
        assert events.next() == {"type": "ping"}
        assert post(web, "alive", b"")[0] == 200
    assert ("page_closed",) not in web.session.calls
    events.close()


def test_a_newer_page_takes_over(web):
    first = Events(web)
    first.next()
    second = Events(web)
    assert first.next() == {"type": "taken"}
    assert first.next() is None
    assert second.next()["type"] == "state"
    web.emit({"type": "end"})
    assert second.next() == {"type": "end"}
    assert web.session.calls.count(("page_opened",)) == 1
    assert ("page_closed",) not in web.session.calls
    first.close()
    second.close()


def test_closing_the_page_is_noticed(web):
    events = Events(web)
    events.next()
    events.close()
    wait_for(lambda: ("page_closed",) in web.session.calls)


@pytest.mark.parametrize(
    "do, call",
    [
        ("accept", "accept"),
        ("decline", "decline"),
        ("always", "always_accept"),
        ("end", "end"),
        ("talk", "talk_start"),
        ("stop", "talk_end"),
    ],
)
def test_actions(web, do, call):
    status, body = action(web, do=do)
    assert status == 200
    assert web.session.calls == [(call,)]
    assert json.loads(body) == {"ok": call == "talk_start"}


def test_choosing_a_peer(web):
    assert action(web, do="choose", peer=PEER)[0] == 200
    assert web.session.calls == [("choose", bytes.fromhex(PEER))]


@pytest.mark.parametrize(
    "body", ['{"do":"choose","peer":"12"}', '{"do":"other"}', "not json", "[]"]
)
def test_bad_actions(web, body):
    assert post(web, "action", body)[0] == 400
    assert web.session.calls == []


def test_audio_packets(web):
    assert post(web, "audio", b"\x00\x03one\x00\x03two")[0] == 200
    assert web.session.calls == [("audio", b"one"), ("audio", b"two")]


def test_a_truncated_audio_body_is_refused(web):
    assert post(web, "audio", b"\x00\x03one\x00\x09two")[0] == 400
    assert web.session.calls == []
