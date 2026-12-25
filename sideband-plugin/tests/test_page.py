"""The talk page in a real Chrome, with a made-up microphone."""

import base64
import threading
import time

import pytest

from test_session import Net, Store

playwright = pytest.importorskip("playwright.sync_api")

PEER = bytes([0xA]) * 16
SPY = """
window.opened = 0; window.streams = []; window.played = 0;
const get = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
navigator.mediaDevices.getUserMedia = async c => {
  window.opened++; const s = await get(c); window.streams.push(s); return s; };
const start = AudioBufferSourceNode.prototype.start;
AudioBufferSourceNode.prototype.start = function (...a) { window.played++; return start.apply(this, a); };
"""
LIVE = """window.streams.flatMap(s => s.getTracks())
          .filter(t => t.readyState === 'live').length"""


@pytest.fixture(scope="module")
def chrome():
    with playwright.sync_playwright() as driver:
        try:
            browser = driver.chromium.launch(
                channel="chrome",
                args=[
                    "--use-fake-device-for-media-stream",
                    "--use-fake-ui-for-media-stream",
                    "--autoplay-policy=user-gesture-required",
                ],
            )
        except playwright.Error as error:
            pytest.skip(f"no Chrome: {error.message.splitlines()[0]}")
        yield browser
        browser.close()


class Rig:
    """The page, the web server and the session, with no Reticulum."""

    def __init__(self, plugin, chrome):
        self.lock = threading.RLock()
        self.web = plugin.Web(None, self.lock, "secret", port=0)
        self.web.start()
        self.net = Net()
        self.session = self.web.session = plugin.Session(
            self.net, self.web, time.monotonic, Store()
        )
        self.context = chrome.new_context(permissions=["microphone"])
        self.page = self.context.new_page()
        self.page.add_init_script(SPY)
        self.page.goto(self.web.url)
        self.page.wait_for_function("document.getElementById('me').textContent")

    def linked(self):
        with self.lock:
            self.session.incoming(PEER)
            self.session.accept()
        self.status("Ready to talk")

    def status(self, text):
        self.page.wait_for_function(
            "t => document.getElementById('status').textContent === t", arg=text
        )

    def sent_audio(self):
        return [c for c in self.net.of("send") if c[0][0] == 1]

    def hold(self):
        box = self.page.locator("#talk").bounding_box()
        self.page.mouse.move(box["x"] + 20, box["y"] + 20)
        self.page.mouse.down()

    def close(self):
        self.context.close()
        self.web.stop()


@pytest.fixture
def rig(plugin, chrome):
    rig = Rig(plugin, chrome)
    yield rig
    rig.close()


def test_the_first_press_talks_when_already_allowed(rig):
    rig.linked()
    rig.page.wait_for_selector("#allow", state="hidden", timeout=3000)
    rig.hold()
    rig.page.wait_for_timeout(1000)
    assert rig.page.evaluate(LIVE) == 1
    rig.page.mouse.up()
    rig.page.wait_for_timeout(500)
    assert rig.sent_audio()
    assert rig.page.evaluate(LIVE) == 0


def test_a_press_released_at_once_never_opens_the_microphone(rig):
    rig.linked()
    rig.page.wait_for_selector("#allow", state="hidden", timeout=3000)
    start = rig.session.talk_start

    def slow():
        time.sleep(0.4)
        return start()

    rig.session.talk_start = slow
    before = rig.page.evaluate("window.opened")
    rig.hold()
    rig.page.mouse.up()
    rig.page.wait_for_timeout(1500)
    assert rig.page.evaluate("window.opened") == before


def test_leaving_the_button_with_space_held_releases_the_microphone(rig):
    rig.linked()
    rig.page.wait_for_selector("#allow", state="hidden", timeout=3000)
    rig.page.focus("#talk")
    rig.page.keyboard.down(" ")
    rig.page.wait_for_timeout(800)
    assert rig.page.evaluate(LIVE) == 1
    rig.page.keyboard.press("Tab")
    rig.page.wait_for_timeout(800)
    assert rig.page.evaluate(LIVE) == 0
    rig.page.keyboard.up(" ")


def test_voice_before_any_touch_asks_for_one_and_then_plays(rig):
    rig.linked()
    packet = base64.b64encode(b"\xf8\xff\xfe").decode()  # a silent Opus packet
    with rig.lock:
        rig.web.emit({"type": "audio", "packet": packet})
    rig.page.wait_for_function(
        "document.getElementById('problem').textContent.includes('Tap')", timeout=3000
    )
    rig.page.mouse.click(5, 5)
    rig.page.wait_for_timeout(300)
    with rig.lock:
        rig.web.emit({"type": "audio", "packet": packet})
    rig.page.wait_for_function("window.played === 1", timeout=3000)
    assert rig.page.inner_text("#problem") == ""


def test_the_page_answers_the_plugin(rig):
    rig.web.ping_every, rig.web.silent_after = 0.3, 1.2
    rig.page.wait_for_timeout(4000)
    assert rig.session.closing_at is None
