#ifndef RMOBL_PTT_INTERNAL_H
#define RMOBL_PTT_INTERNAL_H

/* What ptt_bridge.c and message_bridge.c share. */
#include "ptt_bridge.h"

#include <reticulum_c/rnc_node.h>
#include <reticulum_c/rnc_resource.h>

enum { SENDERS = 32 };

typedef struct sender {
    uint8_t destination[RMOBL_DESTINATION_SIZE];
    uint64_t stamp;
} sender;

enum { INTERFACE_ID = 1, INTERFACE_BITRATE = 10000000, QUEUE_SIZE = 128 };

enum { INBOX_SIZE = 8, PENDING_SIZE = 8 };

/* A received message the host has yet to take. */
typedef struct received_message {
    uint8_t kind;
    uint8_t *data;
    size_t size;
} received_message;

/* A sent message whose arrival is not yet confirmed. An id of 0 is free. */
typedef struct pending_message {
    uint32_t id;
    uint8_t hash[32];
} pending_message;

/* The first link carries what is sent; the others receive. */
enum { OUTBOUND = 0, MESSAGE_LINKS = 3 };

/* A link that carries one long message, or the messages a sender chooses to
 * send over it. */
typedef struct message_link {
    rnc_link *link; /* NULL when free */
    rnc_resource *resource;
    uint8_t id[16];
    int compact; /* carries rmobl.pm */
    uint64_t opened_ms;
    /* The message being sent, until the transfer has its copy. */
    uint8_t *outgoing;
    size_t outgoing_size;
    pending_message *pending;
} message_link;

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

    /* Private messages: see message_bridge.c. */
    int messaging;
    uint8_t message_destination[RMOBL_DESTINATION_SIZE];
    uint8_t compact_destination[RMOBL_DESTINATION_SIZE];
    received_message inbox[INBOX_SIZE];
    size_t inbox_first, inbox_count;
    pending_message pending[PENDING_SIZE];
    uint32_t last_message_id;
    message_link links[MESSAGE_LINKS];
    rnc_resource_event resource_event;

    queued_event queue[QUEUE_SIZE];
    size_t first, count;

    /* Scratch space for events too large for a stack. */
    rnc_node_event node_event;
    rnc_link_event link_event;
};

void rmobl_ptt_push(rmobl_ptt *ptt, int type, const void *data, size_t size);
/* Moves work between the node and the link until both are idle. */
void rmobl_ptt_pump(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms);
/* The first hop's share of the time to hear back over this interface. */
uint64_t rmobl_ptt_first_hop_ms(const rmobl_ptt *ptt);

/* Returns 1 when a node event was about private messages. */
int rmobl_message_event(rmobl_ptt *ptt, const rnc_node_event *event, uint64_t now_ms);
/* Returns 1 when a message link produced an event. */
int rmobl_message_poll(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms);
void rmobl_message_tick(rmobl_ptt *ptt, uint64_t now_ms);
void rmobl_message_free(rmobl_ptt *ptt);

#endif
