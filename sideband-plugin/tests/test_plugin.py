import http.client
import socket

import pytest
import RNS


def free_port():
    with socket.socket() as free:
        free.bind(("127.0.0.1", 0))
        return free.getsockname()[1]


@pytest.fixture
def made(plugin, reticulum, tmp_path, monkeypatch):
    monkeypatch.setattr(RNS.Reticulum, "storagepath", str(tmp_path))
    opened, notes = [], []

    class Plugin(plugin.RmoblPttPlugin):
        port = free_port()

        def open_page(self, url):
            opened.append(url)

        def notify(self, text, url=None):
            notes.append(text)

    return Plugin, opened, notes


def get(url):
    host, path = url[len("http://") :].split("/", 1)
    connection = http.client.HTTPConnection(host, timeout=5)
    connection.request("GET", "/" + path)
    return connection.getresponse().status


def test_a_restart_keeps_identity_secret_and_accept_list(made):
    Plugin, opened, _ = made
    first = Plugin()
    first.start()
    assert get(opened[0]) == 200
    destination = first.net.destination
    first.session.store.save({"ab" * 16})
    first.stop()
    with pytest.raises(OSError):
        get(opened[0])

    second = Plugin()
    second.start()
    assert opened[1] == opened[0]
    assert get(opened[1]) == 200
    assert second.net.destination == destination
    assert second.session.store.load() == {"ab" * 16}
    second.stop()


def test_a_busy_port_is_reported_not_raised(made):
    Plugin, opened, notes = made
    with socket.socket() as taken:
        taken.bind(("127.0.0.1", Plugin.port))
        taken.listen()
        plugin = Plugin()
        plugin.start()
        assert opened == [] and len(notes) == 1
        plugin.stop()


def test_the_secret_is_private_and_long(made, tmp_path):
    Plugin, opened, _ = made
    plugin = Plugin()
    plugin.start()
    plugin.stop()
    secret = tmp_path / "rmobl_ptt" / "secret"
    assert len(secret.read_text()) >= 32
    assert secret.stat().st_mode & 0o077 == 0


def test_sideband_is_given_the_class(plugin):
    assert plugin.plugin_class is plugin.RmoblPttPlugin
    assert plugin.RmoblPttPlugin.service_name == "rmobl_ptt"
