import pathlib
import runpy
import types

import pytest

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
