import RNS
import pytest


@pytest.fixture
def sender():
    return RNS.Identity()


RECIPIENT = bytes(range(16))


def test_packed_length(plugin, sender):
    assert len(plugin.presence_pack(sender, RECIPIENT, 1000, 1)) == 137


def test_unpack_returns_sender_stamp_and_kind(plugin, sender):
    message = plugin.presence_pack(sender, RECIPIENT, 1234567890123, 2)
    assert plugin.presence_unpack(RECIPIENT, message) == (
        RNS.Destination.hash(sender, "rmobl", "ptt"),
        1234567890123,
        2,
    )


def test_another_recipient_refuses_it(plugin, sender):
    message = plugin.presence_pack(sender, RECIPIENT, 1000, 1)
    assert plugin.presence_unpack(bytes(16), message) is None


def test_any_changed_byte_refuses_it(plugin, sender):
    message = plugin.presence_pack(sender, RECIPIENT, 1000, 1)
    for at in range(len(message)):
        changed = bytearray(message)
        changed[at] ^= 1
        assert plugin.presence_unpack(RECIPIENT, bytes(changed)) is None, at


@pytest.mark.parametrize("kind", [0, 3])
def test_other_kinds_are_refused(plugin, sender, kind):
    message = plugin.presence_pack(sender, RECIPIENT, 1000, kind)
    assert plugin.presence_unpack(RECIPIENT, message) is None


def test_short_message_is_refused(plugin, sender):
    message = plugin.presence_pack(sender, RECIPIENT, 1000, 1)
    assert plugin.presence_unpack(RECIPIENT, message[:-1]) is None
