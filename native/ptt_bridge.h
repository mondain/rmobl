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
    RMOBL_PTT_PEER_LEFT  /* data: the destination of a peer that says it is leaving */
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

/* Takes the oldest event and returns its type. data needs
 * RMOBL_PACKET_CAPACITY bytes. */
RMOBL_NODE_API int rmobl_ptt_next(rmobl_ptt *ptt, uint8_t *data, size_t capacity, size_t *size);

#ifdef __cplusplus
}
#endif

#endif
