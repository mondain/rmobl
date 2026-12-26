#ifndef RMOBL_PTT_BRIDGE_H
#define RMOBL_PTT_BRIDGE_H

#include "node_bridge.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Push-to-talk over one Reticulum interface: announces for the "rmobl.ptt"
 * destination and a single encrypted link to one peer at a time. It owns no I/O
 * or clock. The host feeds received packets and ticks, then drains events until
 * RMOBL_PTT_NONE. Times are Unix seconds and monotonic milliseconds. Calls on
 * one instance must be serialized. */
typedef struct rmobl_ptt rmobl_ptt;

#define RMOBL_PTT_PAYLOAD_CAPACITY 400
#define RMOBL_PTT_KEY_SIZE 64

/* What one peer tells another about itself. */
enum rmobl_ptt_presence {
    RMOBL_PTT_JOINING = 0, /* what an announce means; not sent as a message */
    RMOBL_PTT_HERE,
    RMOBL_PTT_LEAVING
};

enum rmobl_ptt_event {
    RMOBL_PTT_NONE = 0,
    RMOBL_PTT_SEND,     /* data: a packet to write to the interface */
    RMOBL_PTT_PEER,     /* data: the destination of an announced peer */
    RMOBL_PTT_LINKED,   /* data: the destination of a peer that answered a call */
    RMOBL_PTT_UNLINKED, /* no data */
    RMOBL_PTT_PAYLOAD,  /* data: bytes the peer sent over the link */
    RMOBL_PTT_INCOMING, /* data: the destination of a peer that called */
    RMOBL_PTT_PEER_HERE, /* data: the destination of a peer that says it is there */
    RMOBL_PTT_PEER_LEFT, /* data: the destination of a peer that says it is leaving */
    RMOBL_PTT_MESSAGE,   /* data: its RMOBL_MESSAGE_* kind, 1 byte; take it
                          * with rmobl_ptt_message_take() */
    RMOBL_PTT_DELIVERED, /* data: the id of a sent message, 4 bytes big endian */
    RMOBL_PTT_FAILED     /* data: the id of a message that was not confirmed */
};

/* Writes a new private identity for the host to keep. */
RMOBL_NODE_API int rmobl_ptt_new_key(uint8_t key[RMOBL_PTT_KEY_SIZE]);
/* The LXMF delivery destination of a private identity: the address Sideband
 * shows for it. */
RMOBL_NODE_API int rmobl_ptt_messaging_address(const uint8_t key[RMOBL_PTT_KEY_SIZE],
    uint8_t destination[RMOBL_DESTINATION_SIZE]);
/* Creates an instance with the identity in key, or with a new one, held only in
 * memory, when key is NULL. bitrate is the interface's in bits per second, which
 * link timeouts and announce limits follow; 0 means a fast network. */
RMOBL_NODE_API rmobl_ptt *rmobl_ptt_create(const uint8_t *key, uint32_t bitrate);
RMOBL_NODE_API void rmobl_ptt_free(rmobl_ptt *ptt);
RMOBL_NODE_API int rmobl_ptt_destination(const rmobl_ptt *ptt,
    uint8_t destination[RMOBL_DESTINATION_SIZE]);

/* Writes what a stamp for the local destination covers. */
RMOBL_NODE_API int rmobl_ptt_stamp_material(const rmobl_ptt *ptt,
    uint8_t material[RMOBL_STAMP_MATERIAL_SIZE]);
/* Announces carry stamp from now on. Returns 0 when it is not the local
 * destination's or falls short of RMOBL_STAMP_COST. Path and link requests are
 * stamped without being asked for. */
RMOBL_NODE_API int rmobl_ptt_set_stamp(rmobl_ptt *ptt, const uint8_t stamp[RMOBL_STAMP_SIZE]);

/* The functions below return 1 on success and 0 otherwise. */
RMOBL_NODE_API int rmobl_ptt_announce(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms);
/* Opens a link to a destination, replacing any other. Returns 0 and asks the
 * network for a path when the peer has not been heard. */
/* Sends one encrypted, signed message to a peer: RMOBL_PTT_HERE or
 * RMOBL_PTT_LEAVING. Unlike announces, these are not rate limited by transport
 * nodes. Returns 0 and asks the network for a path when the peer is unknown. */
RMOBL_NODE_API int rmobl_ptt_tell(rmobl_ptt *ptt,
    const uint8_t destination[RMOBL_DESTINATION_SIZE], int presence,
    uint64_t unix_seconds, uint64_t now_ms);
RMOBL_NODE_API int rmobl_ptt_call(rmobl_ptt *ptt,
    const uint8_t destination[RMOBL_DESTINATION_SIZE], uint64_t unix_seconds, uint64_t now_ms);
RMOBL_NODE_API int rmobl_ptt_hang_up(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms);
RMOBL_NODE_API int rmobl_ptt_send(rmobl_ptt *ptt, const uint8_t *payload, size_t size,
    uint64_t unix_seconds, uint64_t now_ms);
RMOBL_NODE_API int rmobl_ptt_input(rmobl_ptt *ptt, const uint8_t *packet, size_t size,
    uint64_t unix_seconds, uint64_t now_ms);
RMOBL_NODE_API int rmobl_ptt_tick(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms);

/* Private messages, to and from "lxmf.delivery" destinations. A whole message
 * is the recipient, the sender, the sender's signature and the payload; the
 * host makes and reads the payload. */
#define RMOBL_MESSAGE_CAPACITY 16384
#define RMOBL_SIGNATURE_SIZE 64

/* What a taken message is. */
enum {
    RMOBL_MESSAGE_LXMF,              /* a whole message, as above */
    RMOBL_MESSAGE_COMPACT_SIGNED,    /* sender, signature, body */
    RMOBL_MESSAGE_COMPACT_IDENTIFIED /* sender, body: the link vouches for it */
};

/* Lets this instance receive messages, at "lxmf.delivery" and at "rmobl.pm".
 * Announces for the first carry app_data. */
RMOBL_NODE_API int rmobl_ptt_messaging_start(rmobl_ptt *ptt, const uint8_t *app_data,
    size_t size);
RMOBL_NODE_API int rmobl_ptt_messaging_destination(const rmobl_ptt *ptt,
    uint8_t destination[RMOBL_DESTINATION_SIZE]);
RMOBL_NODE_API int rmobl_ptt_messaging_announce(rmobl_ptt *ptt, uint64_t unix_seconds,
    uint64_t now_ms);
/* Sends a whole message to the recipient it names, and sets id, which a later
 * RMOBL_PTT_DELIVERED or RMOBL_PTT_FAILED event carries. Returns 0 and asks the
 * network for a path when the recipient is unknown. */
RMOBL_NODE_API int rmobl_ptt_message_send(rmobl_ptt *ptt, const uint8_t *message,
    size_t size, uint32_t *id, uint64_t unix_seconds, uint64_t now_ms);
/* What a stamp for the messaging destination covers, and announcing with it, as
 * for the push-to-talk destination. */
RMOBL_NODE_API int rmobl_ptt_messaging_stamp_material(const rmobl_ptt *ptt,
    uint8_t material[RMOBL_STAMP_MATERIAL_SIZE]);
RMOBL_NODE_API int rmobl_ptt_messaging_set_stamp(rmobl_ptt *ptt,
    const uint8_t stamp[RMOBL_STAMP_SIZE]);
/* The messaging destination of whoever announced destination, so that someone
 * known by the address they are called at can be written to. Returns 0 when
 * they have not been heard. */
RMOBL_NODE_API int rmobl_ptt_message_address_of(const rmobl_ptt *ptt,
    const uint8_t destination[RMOBL_DESTINATION_SIZE],
    uint8_t address[RMOBL_DESTINATION_SIZE]);
/* "rmobl.pm" messages are to and from RMobl only. Its sender is named by
 * their "lxmf.delivery" address, which is what contacts hold. These are as the
 * functions above, for the "rmobl.pm" destination. */
RMOBL_NODE_API int rmobl_ptt_compact_destination(const rmobl_ptt *ptt,
    uint8_t destination[RMOBL_DESTINATION_SIZE]);
RMOBL_NODE_API int rmobl_ptt_compact_announce(rmobl_ptt *ptt, uint64_t unix_seconds,
    uint64_t now_ms);
RMOBL_NODE_API int rmobl_ptt_compact_stamp_material(const rmobl_ptt *ptt,
    uint8_t material[RMOBL_STAMP_MATERIAL_SIZE]);
RMOBL_NODE_API int rmobl_ptt_compact_set_stamp(rmobl_ptt *ptt,
    const uint8_t stamp[RMOBL_STAMP_SIZE]);
/* The "rmobl.pm" destination of whoever has the messaging address. Returns 0
 * and asks the network for them when they have not been heard. */
RMOBL_NODE_API int rmobl_ptt_compact_address_of(rmobl_ptt *ptt,
    const uint8_t address[RMOBL_DESTINATION_SIZE],
    uint8_t compact[RMOBL_DESTINATION_SIZE], uint64_t unix_seconds, uint64_t now_ms);
/* message is the recipient's "rmobl.pm" destination, the sender's messaging
 * address, their signature and the body. A short one goes as one packet; a
 * long one over a link, where this instance identifies itself and sends only
 * the body. Otherwise as rmobl_ptt_message_send(). */
RMOBL_NODE_API int rmobl_ptt_compact_send(rmobl_ptt *ptt, const uint8_t *message,
    size_t size, uint32_t *id, uint64_t unix_seconds, uint64_t now_ms);
/* Signs data with the local identity. */
RMOBL_NODE_API int rmobl_ptt_message_sign(const rmobl_ptt *ptt, const uint8_t *data,
    size_t size, uint8_t signature[RMOBL_SIGNATURE_SIZE]);
/* Returns 1 when signature over data is the sender's, and 0 when it is not.
 * Returns -1 when the sender's key is not known yet, and asks the network for
 * it. */
RMOBL_NODE_API int rmobl_ptt_message_verify(rmobl_ptt *ptt,
    const uint8_t sender[RMOBL_DESTINATION_SIZE], const uint8_t *data, size_t size,
    const uint8_t signature[RMOBL_SIGNATURE_SIZE], uint64_t unix_seconds, uint64_t now_ms);
/* SHA-256, which message ids and signatures are over. */
RMOBL_NODE_API int rmobl_sha256(const uint8_t *data, size_t size, uint8_t digest[32]);
/* Takes the oldest received message. Returns 0 when there is none, or when
 * capacity is less than it needs. */
RMOBL_NODE_API int rmobl_ptt_message_take(rmobl_ptt *ptt, uint8_t *message,
    size_t capacity, size_t *size);

/* Takes the oldest event and returns its type. data needs
 * RMOBL_PACKET_CAPACITY bytes. */
RMOBL_NODE_API int rmobl_ptt_next(rmobl_ptt *ptt, uint8_t *data, size_t capacity, size_t *size);

#ifdef __cplusplus
}
#endif

#endif
