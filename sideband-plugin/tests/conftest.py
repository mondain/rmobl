import pathlib
import runpy
import socket
import types

import pytest
import RNS

PLUGIN = pathlib.Path(__file__).resolve().parents[1] / "rmobl_ptt.py"


class SidebandServicePlugin:
    """Stands in for the class Sideband gives a plugin's file."""

    def start(self):
        pass

    def stop(self):
        pass


@pytest.fixture(scope="session")
def plugin():
    names = runpy.run_path(
        str(PLUGIN), init_globals={"SidebandServicePlugin": SidebandServicePlugin}
    )
    return types.SimpleNamespace(**names)


@pytest.fixture(scope="session")
def reticulum(tmp_path_factory):
    """One Reticulum for the test run, serving TCP on this computer. It requires
    network stamps, as Reticulum 1.6.2 does unless changed in code."""
    with socket.socket() as free:
        free.bind(("127.0.0.1", 0))
        port = free.getsockname()[1]
    folder = tmp_path_factory.mktemp("reticulum")
    (folder / "config").write_text(
        "[reticulum]\n  enable_transport = No\n  share_instance = No\n"
        "[interfaces]\n  [[test]]\n    type = TCPServerInterface\n"
        "    interface_enabled = True\n    listen_ip = 127.0.0.1\n"
        f"    listen_port = {port}\n"
    )
    RNS.Reticulum(str(folder), loglevel=RNS.LOG_ERROR)
    return port
