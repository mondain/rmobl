# RMobl push-to-talk for Sideband. A service plugin that speaks RMobl's own
# push-to-talk protocol over Reticulum and serves a page to talk from.
#
# Licensed under CC BY-NC-SA 4.0; see LICENSE beside this file. The rest of the
# RMobl repository is MIT licensed.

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
