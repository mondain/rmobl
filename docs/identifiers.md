# Identities and addresses

LXMF has no identity of its own. An "LXMF address" is one of the Reticulum
destinations that a Reticulum identity owns.

| Thing | What it is |
| --- | --- |
| Identity | A key pair. It is the secret that is exported and imported. |
| Destination | A 16 byte address (32 hex characters), hashed from the identity's public key and a name. |

## The names RMobl uses

Each name gives the same identity a different address.

| Name | Used for | Where it shows |
| --- | --- | --- |
| `rmobl.ptt` | Calls and push-to-talk | "Your destination" on the main screen |
| `lxmf.delivery` | LXMF messages | "Your messaging address" on the Messages screen |
| `rmobl.pm` | RMobl's own message format | Never shown |

## In practice

- The addresses look alike but are not interchangeable. A contact's Reticulum
  destination is for calling; their messaging address is for messages.
- One address cannot be worked out from another alone. It takes the public
  key, which arrives in an announcement. That is why RMobl fills in an RMobl
  contact's messaging address only after it has heard them.
- The `rmobl.pm` address is never typed in. RMobl derives it from the
  messaging address once it knows the key.
- Sharing an identity shares addresses. If RMobl uses an identity imported
  from Sideband, both apps have the same `lxmf.delivery` address. They cannot
  message each other, and a message sent to it can reach either.
- A different identity changes all three addresses.
