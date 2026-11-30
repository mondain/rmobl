#include "ptt_bridge.h"
#include "node_random.h"

#include <reticulum_c/rnc_node.h>
#include <stdlib.h>
#include <string.h>

static const char *const destination_name = "rmobl.ptt";

enum { INTERFACE_ID = 1, INTERFACE_BITRATE = 10000000, QUEUE_SIZE = 128 };

typedef struct queued_event {
    int type;
    size_t size;
    uint8_t data[RMOBL_PACKET_CAPACITY];
} queued_event;

struct rmobl_ptt {
    rnc_identity identity;
    rnc_node *node;
    uint8_t destination[RMOBL_DESTINATION_SIZE];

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
    if (rnc_link_accept(ptt->link, &ptt->identity, ptt->destination, request, now_ms) != RNC_OK ||
        rnc_link_address(ptt->link, ptt->link_id) != RNC_OK ||
        rnc_node_bind_link_on(ptt->node, ptt->link_id, INTERFACE_ID) != RNC_OK) {
        (void)rnc_node_unbind_link(ptt->node, ptt->link_id);
        rnc_link_free(ptt->link);
        ptt->link = NULL;
    }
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

rmobl_ptt *rmobl_ptt_create(const uint8_t *key) {
    rmobl_ptt *ptt = calloc(1, sizeof(*ptt));
    if (ptt == NULL) {
        return NULL;
    }
    if ((key == NULL ? rnc_identity_generate(&ptt->identity, rmobl_random, NULL)
                     : rnc_identity_from_private(&ptt->identity, key)) != RNC_OK ||
        (ptt->node = rnc_node_new(&ptt->identity, 0, rmobl_random, NULL)) == NULL ||
        rnc_node_add_interface(ptt->node, INTERFACE_ID, INTERFACE_BITRATE) != RNC_OK ||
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

int rmobl_ptt_announce(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms) {
    if (ptt == NULL ||
        rnc_node_announce(ptt->node, ptt->destination, unix_seconds, now_ms) != RNC_OK) {
        return 0;
    }
    pump(ptt, unix_seconds, now_ms);
    return 1;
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
    opened = rnc_link_configure_establishment(ptt->link, route.hops, 6000) == RNC_OK &&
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
