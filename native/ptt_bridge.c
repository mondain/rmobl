#include "ptt_bridge.h"
#include "node_random.h"

#include <reticulum_c/rnc_netstamp.h>
#include <reticulum_c/rnc_node.h>
#include <stdlib.h>
#include <string.h>

static const char *const destination_name = "rmobl.ptt";

/* A presence message, encrypted to its recipient: the sender's public key, a
 * big-endian stamp that only grows, the presence, and the sender's signature
 * over a context label, the recipient and those three. */
static const char presence_context[] = "rmobl.ptt presence";
enum {
    KEY_AT = 0,
    STAMP_AT = 64,
    KIND_AT = 72,
    SIGNATURE_AT = 73,
    MESSAGE_SIZE = SIGNATURE_AT + 64,
    CONTEXT_SIZE = sizeof(presence_context) - 1,
    SIGNED_SIZE = CONTEXT_SIZE + RMOBL_DESTINATION_SIZE + SIGNATURE_AT,
    SENDERS = 32,
    /* What a link's first hop is given, before the time for one packet. */
    FIRST_HOP_MS = 6000,
    /* Messages are not retried, so their delivery proofs are not awaited. */
    PROOF_TIMEOUT_MS = 1000
};

typedef struct sender {
    uint8_t destination[RMOBL_DESTINATION_SIZE];
    uint64_t stamp;
} sender;

enum { INTERFACE_ID = 1, INTERFACE_BITRATE = 10000000, QUEUE_SIZE = 128 };

typedef struct queued_event {
    int type;
    size_t size;
    uint8_t data[RMOBL_PACKET_CAPACITY];
} queued_event;

struct rmobl_ptt {
    rnc_identity identity;
    rnc_node *node;
    uint32_t bitrate;
    uint8_t destination[RMOBL_DESTINATION_SIZE];

    /* The last stamp sent, and the newest accepted from recent senders. */
    uint64_t sent_stamp;
    sender senders[SENDERS];
    size_t next_sender;

    /* The one link, or NULL. */
    rnc_link *link;
    uint8_t link_id[16];
    uint8_t peer[RMOBL_DESTINATION_SIZE];
    int outgoing;
    int connected; /* the peer is known and the link is usable */

    queued_event queue[QUEUE_SIZE];
    size_t first, count;

    /* Scratch space for events too large for a stack. */
    rnc_node_event node_event;
    rnc_link_event link_event;
};

static void push(rmobl_ptt *ptt, int type, const void *data, size_t size) {
    queued_event *event;
    if (ptt->count == QUEUE_SIZE || size > RMOBL_PACKET_CAPACITY) {
        return;
    }
    event = &ptt->queue[(ptt->first + ptt->count++) % QUEUE_SIZE];
    event->type = type;
    event->size = size;
    if (size > 0) {
        memcpy(event->data, data, size);
    }
}

static void release_link(rmobl_ptt *ptt) {
    (void)rnc_node_unbind_link(ptt->node, ptt->link_id);
    rnc_link_free(ptt->link);
    ptt->link = NULL;
    ptt->connected = 0;
    push(ptt, RMOBL_PTT_UNLINKED, NULL, 0);
}

static void connected(rmobl_ptt *ptt) {
    ptt->connected = 1;
    push(ptt, ptt->outgoing ? RMOBL_PTT_LINKED : RMOBL_PTT_INCOMING,
         ptt->peer, sizeof(ptt->peer));
}

/* Returns 1 when the link produced an event. */
static int poll_link(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms) {
    rnc_link_event *event = &ptt->link_event;
    rnc_identity remote;
    uint8_t name_hash[10];
    if (ptt->link == NULL || rnc_link_poll(ptt->link, event) != RNC_OK) {
        return 0;
    }
    switch (event->type) {
    case RNC_LINK_SEND:
        (void)rnc_node_send(ptt->node, &event->packet, unix_seconds, now_ms);
        break;
    case RNC_LINK_ACTIVE:
        /* The caller names itself; the answerer waits for that. */
        if (ptt->outgoing &&
            rnc_link_identify(ptt->link, &ptt->identity, now_ms) == RNC_OK) {
            connected(ptt);
        }
        break;
    case RNC_LINK_IDENTIFIED:
        if (!ptt->outgoing && rnc_link_remote_identity(ptt->link, &remote) == RNC_OK &&
            rnc_destination_hash(destination_name, &remote, name_hash, ptt->peer) == RNC_OK) {
            connected(ptt);
        }
        break;
    case RNC_LINK_PACKET:
        if (ptt->connected && event->context == 0 &&
            event->size <= RMOBL_PTT_PAYLOAD_CAPACITY) {
            push(ptt, RMOBL_PTT_PAYLOAD, event->data, event->size);
        }
        break;
    case RNC_LINK_CLOSED:
        release_link(ptt);
        break;
    default:
        break;
    }
    return 1;
}

/* Transport nodes drop path requests without a stamp. This one is cheap enough,
 * some 60000 hashes, to search for as the request is made. */
static int stamp_path_request(void *context, const uint8_t material[32], uint8_t stamp[14]) {
    static const double path_request_cost = 15.8; /* the reference's default */
    (void)context;
    return rnc_netstamp_find(material, 32, path_request_cost, rmobl_random, NULL, 0, stamp,
                             NULL) == RNC_OK;
}

/* The first hop's share of the time to establish a link: as the reference, with
 * one packet at the interface's bitrate added. */
static uint64_t first_hop_ms(const rmobl_ptt *ptt) {
    return FIRST_HOP_MS + (uint64_t)RNC_MTU * 8u * 1000u / ptt->bitrate;
}

static void accept_link(rmobl_ptt *ptt, const rnc_packet *request, uint64_t now_ms) {
    /* One conversation at a time: further requests go unanswered. */
    if (ptt->link != NULL ||
        rnc_node_check_link_request(ptt->node, ptt->destination, request) != RNC_OK) {
        return;
    }
    ptt->link = rnc_link_new(rmobl_random, NULL);
    if (ptt->link == NULL) {
        return;
    }
    ptt->outgoing = 0;
    ptt->connected = 0;
    /* On a fast network the answering side keeps the library's longer wait. */
    if ((ptt->bitrate < INTERFACE_BITRATE &&
         rnc_link_configure_establishment(ptt->link, request->hops, first_hop_ms(ptt)) != RNC_OK) ||
        rnc_link_accept(ptt->link, &ptt->identity, ptt->destination, request, now_ms) != RNC_OK ||
        rnc_link_address(ptt->link, ptt->link_id) != RNC_OK ||
        rnc_node_bind_link_on(ptt->node, ptt->link_id, INTERFACE_ID) != RNC_OK) {
        (void)rnc_node_unbind_link(ptt->node, ptt->link_id);
        rnc_link_free(ptt->link);
        ptt->link = NULL;
    }
}

static void signed_bytes(uint8_t output[SIGNED_SIZE], const uint8_t *recipient,
                         const uint8_t *message) {
    memcpy(output, presence_context, CONTEXT_SIZE);
    memcpy(output + CONTEXT_SIZE, recipient, RMOBL_DESTINATION_SIZE);
    memcpy(output + CONTEXT_SIZE + RMOBL_DESTINATION_SIZE, message, SIGNATURE_AT);
}

/* Returns 1 unless a message this new was already accepted from the sender. */
static int newer(rmobl_ptt *ptt, const uint8_t *destination, uint64_t stamp) {
    sender *entry;
    for (size_t i = 0; i < SENDERS; ++i) {
        entry = &ptt->senders[i];
        if (memcmp(entry->destination, destination, RMOBL_DESTINATION_SIZE) == 0) {
            if (stamp <= entry->stamp) {
                return 0;
            }
            entry->stamp = stamp;
            return 1;
        }
    }
    entry = &ptt->senders[ptt->next_sender];
    ptt->next_sender = (ptt->next_sender + 1) % SENDERS;
    memcpy(entry->destination, destination, RMOBL_DESTINATION_SIZE);
    entry->stamp = stamp;
    return 1;
}

static void receive_message(rmobl_ptt *ptt, const rnc_packet *packet, uint64_t now_ms) {
    uint8_t message[RMOBL_PACKET_CAPACITY], covered[SIGNED_SIZE];
    uint8_t name_hash[10], from[RMOBL_DESTINATION_SIZE];
    rnc_identity remote;
    rnc_route route;
    uint64_t stamp = 0;
    size_t size;
    if (rnc_identity_decrypt(&ptt->identity, packet->data, packet->data_size, message,
                             sizeof(message), &size) != RNC_OK ||
        size != MESSAGE_SIZE ||
        (message[KIND_AT] != RMOBL_PTT_HERE && message[KIND_AT] != RMOBL_PTT_LEAVING) ||
        rnc_identity_from_public(&remote, message + KEY_AT) != RNC_OK ||
        rnc_destination_hash(destination_name, &remote, name_hash, from) != RNC_OK) {
        return;
    }
    signed_bytes(covered, ptt->destination, message);
    if (rnc_identity_verify(&remote, covered, sizeof(covered), message + SIGNATURE_AT) != RNC_OK) {
        return;
    }
    for (int i = STAMP_AT; i < KIND_AT; ++i) {
        stamp = (stamp << 8) | message[i];
    }
    if (!newer(ptt, from, stamp)) {
        return;
    }
    /* Ask for a path now, so that this peer can be answered and called. */
    if (message[KIND_AT] == RMOBL_PTT_HERE &&
        rnc_node_lookup(ptt->node, from, now_ms, &route) != RNC_OK) {
        (void)rnc_node_request_path(ptt->node, from, now_ms);
    }
    push(ptt, message[KIND_AT] == RMOBL_PTT_HERE ? RMOBL_PTT_PEER_HERE : RMOBL_PTT_PEER_LEFT,
         from, sizeof(from));
}

/* Returns 1 when the node produced an event. */
static int poll_node(rmobl_ptt *ptt, uint64_t now_ms) {
    rnc_node_event *event = &ptt->node_event;
    if (rnc_node_poll(ptt->node, event) != RNC_OK) {
        return 0;
    }
    if (event->type == RNC_NODE_SEND) {
        uint8_t wire[RMOBL_PACKET_CAPACITY];
        size_t size;
        if (rnc_packet_encode(&event->packet, wire, sizeof(wire), &size) == RNC_OK) {
            push(ptt, RMOBL_PTT_SEND, wire, size);
        }
    } else if (event->type == RNC_NODE_ANNOUNCE) {
        const rnc_announce *announce = &event->route.announce;
        if (rnc_announce_matches_aspect(announce, destination_name) &&
            memcmp(announce->destination, ptt->destination, sizeof(ptt->destination)) != 0) {
            push(ptt, RMOBL_PTT_PEER, announce->destination, RMOBL_DESTINATION_SIZE);
        }
    } else if (event->type == RNC_NODE_LOCAL) {
        if ((event->packet.flags & 3u) == RNC_LINKREQUEST) {
            accept_link(ptt, &event->packet, now_ms);
        } else if ((event->packet.flags & 3u) == RNC_DATA &&
                   ((event->packet.flags >> 2) & 3u) == RNC_SINGLE &&
                   memcmp(event->packet.destination, ptt->destination, 16) == 0) {
            receive_message(ptt, &event->packet, now_ms);
        } else if (ptt->link != NULL &&
                   memcmp(event->packet.destination, ptt->link_id, 16) == 0) {
            (void)rnc_link_input(ptt->link, &event->packet, now_ms);
        }
    }
    return 1;
}

/* Moves work between the node and the link until both are idle. */
static void pump(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms) {
    int progressed = 1;
    while (progressed) {
        progressed = poll_link(ptt, unix_seconds, now_ms);
        progressed |= poll_node(ptt, now_ms);
    }
}

static void drop_link(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms) {
    if (ptt->link == NULL) {
        return;
    }
    /* Tell the peer where possible; the link reports CLOSED when it queues that. */
    if (rnc_link_close(ptt->link, now_ms) == RNC_OK) {
        pump(ptt, unix_seconds, now_ms);
    }
    if (ptt->link != NULL) {
        release_link(ptt);
    }
}

int rmobl_ptt_new_key(uint8_t key[RMOBL_PTT_KEY_SIZE]) {
    rnc_identity identity;
    if (key == NULL || rnc_identity_generate(&identity, rmobl_random, NULL) != RNC_OK) {
        return 0;
    }
    memcpy(key, identity.private_key, RMOBL_PTT_KEY_SIZE);
    rnc_identity_clear(&identity);
    return 1;
}

int rmobl_ptt_messaging_address(const uint8_t key[RMOBL_PTT_KEY_SIZE],
                                uint8_t destination[RMOBL_DESTINATION_SIZE]) {
    rnc_identity identity;
    uint8_t name_hash[10];
    int found;
    if (key == NULL || destination == NULL ||
        rnc_identity_from_private(&identity, key) != RNC_OK) {
        return 0;
    }
    found = rnc_destination_hash("lxmf.delivery", &identity, name_hash, destination) == RNC_OK;
    rnc_identity_clear(&identity);
    return found;
}

rmobl_ptt *rmobl_ptt_create(const uint8_t *key, uint32_t bitrate) {
    rmobl_ptt *ptt = calloc(1, sizeof(*ptt));
    if (ptt == NULL) {
        return NULL;
    }
    ptt->bitrate = bitrate != 0 ? bitrate : INTERFACE_BITRATE;
    if ((key == NULL ? rnc_identity_generate(&ptt->identity, rmobl_random, NULL)
                     : rnc_identity_from_private(&ptt->identity, key)) != RNC_OK ||
        (ptt->node = rnc_node_new(&ptt->identity, 0, rmobl_random, NULL)) == NULL ||
        rnc_node_add_interface(ptt->node, INTERFACE_ID, ptt->bitrate) != RNC_OK ||
        rnc_node_set_stamp_provider(ptt->node, stamp_path_request, NULL) != RNC_OK ||
        rnc_node_add_destination(ptt->node, &ptt->identity, destination_name, NULL, 0,
                                 ptt->destination) != RNC_OK) {
        rmobl_ptt_free(ptt);
        return NULL;
    }
    return ptt;
}

void rmobl_ptt_free(rmobl_ptt *ptt) {
    if (ptt == NULL) {
        return;
    }
    rnc_link_free(ptt->link);
    rnc_node_free(ptt->node);
    rnc_identity_clear(&ptt->identity);
    free(ptt);
}

int rmobl_ptt_destination(const rmobl_ptt *ptt,
                          uint8_t destination[RMOBL_DESTINATION_SIZE]) {
    if (ptt == NULL || destination == NULL) {
        return 0;
    }
    memcpy(destination, ptt->destination, RMOBL_DESTINATION_SIZE);
    return 1;
}

int rmobl_ptt_stamp_material(const rmobl_ptt *ptt,
                             uint8_t material[RMOBL_STAMP_MATERIAL_SIZE]) {
    return ptt != NULL && material != NULL &&
           rnc_node_destination_stamp_material(ptt->node, ptt->destination, material) == RNC_OK;
}

int rmobl_ptt_set_stamp(rmobl_ptt *ptt, const uint8_t stamp[RMOBL_STAMP_SIZE]) {
    return ptt != NULL && stamp != NULL &&
           rnc_node_set_stamp_emission(ptt->node, 0, RMOBL_STAMP_COST) == RNC_OK &&
           rnc_node_set_destination_stamp(ptt->node, ptt->destination, stamp) == RNC_OK;
}

int rmobl_ptt_announce(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms) {
    if (ptt == NULL ||
        rnc_node_announce(ptt->node, ptt->destination, unix_seconds, now_ms) != RNC_OK) {
        return 0;
    }
    pump(ptt, unix_seconds, now_ms);
    return 1;
}

int rmobl_ptt_tell(rmobl_ptt *ptt, const uint8_t destination[RMOBL_DESTINATION_SIZE],
                   int presence, uint64_t unix_seconds, uint64_t now_ms) {
    uint8_t message[MESSAGE_SIZE], covered[SIGNED_SIZE], hash[32];
    rnc_route route;
    uint64_t stamp;
    int sent;
    if (ptt == NULL || destination == NULL ||
        (presence != RMOBL_PTT_HERE && presence != RMOBL_PTT_LEAVING)) {
        return 0;
    }
    if (rnc_node_lookup(ptt->node, destination, now_ms, &route) != RNC_OK) {
        (void)rnc_node_request_path(ptt->node, destination, now_ms);
        pump(ptt, unix_seconds, now_ms);
        return 0;
    }
    stamp = unix_seconds * 1000u;
    if (stamp <= ptt->sent_stamp) {
        stamp = ptt->sent_stamp + 1;
    }
    memcpy(message + KEY_AT, ptt->identity.public_key, STAMP_AT - KEY_AT);
    for (int i = 0; i < KIND_AT - STAMP_AT; ++i) {
        message[STAMP_AT + i] = (uint8_t)(stamp >> (56 - 8 * i));
    }
    message[KIND_AT] = (uint8_t)presence;
    signed_bytes(covered, destination, message);
    if (rnc_identity_sign(&ptt->identity, covered, sizeof(covered), message + SIGNATURE_AT) !=
        RNC_OK) {
        return 0;
    }
    sent = rnc_node_send_single(ptt->node, destination, message, sizeof(message),
                                PROOF_TIMEOUT_MS, unix_seconds, now_ms, hash) == RNC_OK;
    if (sent) {
        ptt->sent_stamp = stamp;
    }
    pump(ptt, unix_seconds, now_ms);
    return sent;
}

int rmobl_ptt_call(rmobl_ptt *ptt, const uint8_t destination[RMOBL_DESTINATION_SIZE],
                   uint64_t unix_seconds, uint64_t now_ms) {
    rnc_route route;
    int opened;
    if (ptt == NULL || destination == NULL) {
        return 0;
    }
    drop_link(ptt, unix_seconds, now_ms);
    if (rnc_node_lookup(ptt->node, destination, now_ms, &route) != RNC_OK) {
        (void)rnc_node_request_path(ptt->node, destination, now_ms);
        pump(ptt, unix_seconds, now_ms);
        return 0;
    }
    ptt->link = rnc_link_new(rmobl_random, NULL);
    if (ptt->link == NULL) {
        return 0;
    }
    ptt->outgoing = 1;
    ptt->connected = 0;
    memcpy(ptt->peer, destination, sizeof(ptt->peer));
    opened = rnc_link_configure_establishment(ptt->link, route.hops, first_hop_ms(ptt)) == RNC_OK &&
             rnc_link_open(ptt->link, &route.announce, now_ms) == RNC_OK &&
             rnc_link_address(ptt->link, ptt->link_id) == RNC_OK &&
             rnc_node_bind_link_on(ptt->node, ptt->link_id, route.interface_id) == RNC_OK;
    if (!opened) {
        (void)rnc_node_unbind_link(ptt->node, ptt->link_id);
        rnc_link_free(ptt->link);
        ptt->link = NULL;
        return 0;
    }
    pump(ptt, unix_seconds, now_ms);
    return 1;
}

int rmobl_ptt_hang_up(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms) {
    if (ptt == NULL || ptt->link == NULL) {
        return 0;
    }
    drop_link(ptt, unix_seconds, now_ms);
    pump(ptt, unix_seconds, now_ms);
    return 1;
}

int rmobl_ptt_send(rmobl_ptt *ptt, const uint8_t *payload, size_t size,
                   uint64_t unix_seconds, uint64_t now_ms) {
    if (ptt == NULL || payload == NULL || size == 0 || size > RMOBL_PTT_PAYLOAD_CAPACITY ||
        !ptt->connected ||
        rnc_link_send_packet(ptt->link, 0, payload, size, now_ms) != RNC_OK) {
        return 0;
    }
    pump(ptt, unix_seconds, now_ms);
    return 1;
}

int rmobl_ptt_input(rmobl_ptt *ptt, const uint8_t *packet, size_t size,
                    uint64_t unix_seconds, uint64_t now_ms) {
    rnc_packet decoded;
    int accepted;
    if (ptt == NULL || packet == NULL ||
        rnc_packet_decode(packet, size, &decoded) != RNC_OK) {
        return 0;
    }
    accepted = rnc_node_input(ptt->node, INTERFACE_ID, &decoded, unix_seconds, now_ms) == RNC_OK;
    pump(ptt, unix_seconds, now_ms);
    return accepted;
}

int rmobl_ptt_tick(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms) {
    if (ptt == NULL || rnc_node_tick(ptt->node, unix_seconds, now_ms) != RNC_OK) {
        return 0;
    }
    if (ptt->link != NULL) {
        (void)rnc_link_tick(ptt->link, now_ms);
    }
    pump(ptt, unix_seconds, now_ms);
    return 1;
}

int rmobl_ptt_next(rmobl_ptt *ptt, uint8_t *data, size_t capacity, size_t *size) {
    const queued_event *event;
    int type;
    if (ptt == NULL || data == NULL || size == NULL || ptt->count == 0) {
        return RMOBL_PTT_NONE;
    }
    event = &ptt->queue[ptt->first];
    if (event->size > capacity) {
        return RMOBL_PTT_NONE;
    }
    type = event->type;
    *size = event->size;
    memcpy(data, event->data, event->size);
    ptt->first = (ptt->first + 1) % QUEUE_SIZE;
    ptt->count--;
    return type;
}
