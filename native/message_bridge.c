#include "ptt_internal.h"
#include "node_random.h"

#include <stdlib.h>
#include <string.h>

static const char *const message_name = "lxmf.delivery";

static void finish(rmobl_ptt *ptt, pending_message *pending, int delivered);

static void release(rmobl_ptt *ptt, message_link *entry) {
    if (entry->link == NULL) {
        return;
    }
    if (entry->pending != NULL) {
        finish(ptt, entry->pending, 0);
    }
    rnc_resource_free(entry->resource);
    (void)rnc_node_unbind_link(ptt->node, entry->id);
    rnc_link_free(entry->link);
    free(entry->outgoing);
    memset(entry, 0, sizeof(*entry));
}

/* A link reports CLOSED after it has queued the word for its peer. */
static void close_link(rmobl_ptt *ptt, message_link *entry, uint64_t now_ms) {
    if (rnc_link_close(entry->link, now_ms) != RNC_OK) {
        release(ptt, entry);
    }
}

/* A single packet is addressed to the recipient, so it leaves that out. */
static void keep(rmobl_ptt *ptt, const uint8_t *message, size_t size) {
    received_message *entry;
    uint8_t *data;
    if (ptt->inbox_count == INBOX_SIZE || (data = malloc(size)) == NULL) {
        return;
    }
    memcpy(data, message, size);
    entry = &ptt->inbox[(ptt->inbox_first + ptt->inbox_count++) % INBOX_SIZE];
    entry->data = data;
    entry->size = size;
    rmobl_ptt_push(ptt, RMOBL_PTT_MESSAGE, NULL, 0);
}

static void receive_single(rmobl_ptt *ptt, const rnc_packet *packet) {
    uint8_t message[RMOBL_DESTINATION_SIZE + RNC_MTU];
    size_t size;
    if (rnc_identity_decrypt(&ptt->identity, packet->data, packet->data_size,
                             message + RMOBL_DESTINATION_SIZE, RNC_MTU, &size) != RNC_OK) {
        return;
    }
    memcpy(message, ptt->message_destination, RMOBL_DESTINATION_SIZE);
    keep(ptt, message, RMOBL_DESTINATION_SIZE + size);
}

static void finish(rmobl_ptt *ptt, pending_message *pending, int delivered) {
    const uint8_t id[4] = {(uint8_t)(pending->id >> 24), (uint8_t)(pending->id >> 16),
                           (uint8_t)(pending->id >> 8), (uint8_t)pending->id};
    pending->id = 0;
    rmobl_ptt_push(ptt, delivered ? RMOBL_PTT_DELIVERED : RMOBL_PTT_FAILED, id, sizeof(id));
}

/* A whole message that came over a link names its recipient itself. */
static void receive_whole(rmobl_ptt *ptt, const uint8_t *message, size_t size) {
    if (size > 2 * RMOBL_DESTINATION_SIZE && size <= RMOBL_MESSAGE_CAPACITY &&
        memcmp(message, ptt->message_destination, RMOBL_DESTINATION_SIZE) == 0) {
        keep(ptt, message, size);
    }
}

/* The sender of a packet over a link waits to be told that it arrived. */
static void prove(rmobl_ptt *ptt, const message_link *entry, const rnc_packet *packet,
                  uint64_t unix_seconds, uint64_t now_ms) {
    rnc_packet proof;
    memset(&proof, 0, sizeof(proof));
    proof.flags = (uint8_t)((RNC_LINK << 2) | RNC_PROOF);
    memcpy(proof.destination, entry->id, sizeof(entry->id));
    if (rnc_packet_hash(packet, proof.data) != RNC_OK ||
        rnc_identity_sign(&ptt->identity, proof.data, 32, proof.data + 32) != RNC_OK) {
        return;
    }
    proof.data_size = 32 + RMOBL_SIGNATURE_SIZE;
    (void)rnc_node_send(ptt->node, &proof, unix_seconds, now_ms);
}

/* The oldest receiving link gives way to a new one. */
static void accept_link(rmobl_ptt *ptt, const rnc_packet *request, uint64_t now_ms) {
    message_link *entry = NULL;
    if (rnc_node_check_link_request(ptt->node, ptt->message_destination, request) != RNC_OK) {
        return;
    }
    for (int i = OUTBOUND + 1; i < MESSAGE_LINKS; ++i) {
        message_link *other = &ptt->links[i];
        if (entry == NULL || (entry->link != NULL &&
                              (other->link == NULL || other->opened_ms < entry->opened_ms))) {
            entry = other;
        }
    }
    release(ptt, entry);
    entry->link = rnc_link_new(rmobl_random, NULL);
    entry->opened_ms = now_ms;
    if (entry->link == NULL ||
        rnc_link_accept(entry->link, &ptt->identity, ptt->message_destination, request,
                        now_ms) != RNC_OK ||
        rnc_link_address(entry->link, entry->id) != RNC_OK ||
        rnc_node_bind_link_on(ptt->node, entry->id, INTERFACE_ID) != RNC_OK ||
        (entry->resource = rnc_resource_new(entry->link, RMOBL_MESSAGE_CAPACITY,
                                            rmobl_random, NULL)) == NULL) {
        release(ptt, entry);
    }
}

static int poll_link(rmobl_ptt *ptt, message_link *entry, uint64_t unix_seconds,
                     uint64_t now_ms) {
    rnc_link_event *event = &ptt->link_event;
    const rnc_resource_options options = {0};
    if (entry->link == NULL || rnc_link_poll(entry->link, event) != RNC_OK) {
        return 0;
    }
    switch (event->type) {
    case RNC_LINK_SEND:
        (void)rnc_node_send(ptt->node, &event->packet, unix_seconds, now_ms);
        break;
    case RNC_LINK_ACTIVE:
        if (entry->outgoing != NULL) {
            (void)rnc_link_identify(entry->link, &ptt->identity, now_ms);
            if (rnc_resource_send(entry->resource, entry->outgoing, entry->outgoing_size,
                                  &options, now_ms) != RNC_OK) {
                release(ptt, entry);
                break;
            }
            free(entry->outgoing);
            entry->outgoing = NULL;
        }
        break;
    case RNC_LINK_PACKET:
        if (event->context == 0 && entry != &ptt->links[OUTBOUND]) {
            prove(ptt, entry, &event->packet, unix_seconds, now_ms);
            receive_whole(ptt, event->data, event->size);
        } else if (event->context == 2 && entry != &ptt->links[OUTBOUND]) {
            (void)rnc_resource_accept(entry->resource, event->data, event->size, now_ms);
        } else {
            (void)rnc_resource_input(entry->resource, event, now_ms);
        }
        break;
    case RNC_LINK_RESOURCE_PACKET:
        (void)rnc_resource_input(entry->resource, event, now_ms);
        break;
    case RNC_LINK_CLOSED:
        release(ptt, entry);
        break;
    default:
        break;
    }
    return 1;
}

static int poll_resource(rmobl_ptt *ptt, message_link *entry, uint64_t now_ms) {
    rnc_resource_event *event = &ptt->resource_event;
    uint8_t *data;
    size_t size;
    if (entry->resource == NULL ||
        rnc_resource_poll(entry->resource, event) != RNC_OK) {
        return 0;
    }
    if (event->type == RNC_RESOURCE_COMPLETE && event->outgoing) {
        if (entry->pending != NULL) {
            finish(ptt, entry->pending, 1);
            entry->pending = NULL;
        }
        close_link(ptt, entry, now_ms);
    } else if (event->type == RNC_RESOURCE_COMPLETE) {
        if ((data = malloc(RMOBL_MESSAGE_CAPACITY)) != NULL &&
            rnc_resource_read(entry->resource, data, RMOBL_MESSAGE_CAPACITY, &size) == RNC_OK) {
            receive_whole(ptt, data, size);
        }
        free(data);
    } else if (event->type == RNC_RESOURCE_FAILED && event->outgoing) {
        close_link(ptt, entry, now_ms);
    }
    return 1;
}

int rmobl_message_poll(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms) {
    int progressed = 0;
    for (int i = 0; i < MESSAGE_LINKS; ++i) {
        progressed |= poll_link(ptt, &ptt->links[i], unix_seconds, now_ms);
        progressed |= poll_resource(ptt, &ptt->links[i], now_ms);
    }
    return progressed;
}

void rmobl_message_tick(rmobl_ptt *ptt, uint64_t now_ms) {
    for (int i = 0; i < MESSAGE_LINKS; ++i) {
        message_link *entry = &ptt->links[i];
        if (entry->link != NULL) {
            (void)rnc_link_tick(entry->link, now_ms);
        }
        if (entry->resource != NULL) {
            (void)rnc_resource_tick(entry->resource, now_ms);
            (void)rnc_resource_pump(entry->resource, now_ms);
        }
    }
}

int rmobl_message_event(rmobl_ptt *ptt, const rnc_node_event *event, uint64_t now_ms) {
    if (!ptt->messaging) {
        return 0;
    }
    if (event->type == RNC_NODE_RECEIPT) {
        for (int i = 0; i < PENDING_SIZE; ++i) {
            pending_message *pending = &ptt->pending[i];
            if (pending->id != 0 && event->receipt_status != RNC_RECEIPT_SENT &&
                memcmp(pending->hash, event->receipt_hash, sizeof(pending->hash)) == 0) {
                finish(ptt, pending, event->receipt_status == RNC_RECEIPT_DELIVERED);
                return 1;
            }
        }
        return 0;
    }
    if (event->type == RNC_NODE_LOCAL && (event->packet.flags & 3u) == RNC_DATA &&
        ((event->packet.flags >> 2) & 3u) == RNC_SINGLE &&
        memcmp(event->packet.destination, ptt->message_destination,
               RMOBL_DESTINATION_SIZE) == 0) {
        receive_single(ptt, &event->packet);
        return 1;
    }
    if (event->type != RNC_NODE_LOCAL) {
        return 0;
    }
    if ((event->packet.flags & 3u) == RNC_LINKREQUEST &&
        memcmp(event->packet.destination, ptt->message_destination,
               RMOBL_DESTINATION_SIZE) == 0) {
        accept_link(ptt, &event->packet, now_ms);
        return 1;
    }
    for (int i = 0; i < MESSAGE_LINKS; ++i) {
        if (ptt->links[i].link != NULL &&
            memcmp(event->packet.destination, ptt->links[i].id, 16) == 0) {
            (void)rnc_link_input(ptt->links[i].link, &event->packet, now_ms);
            return 1;
        }
    }
    return 0;
}

void rmobl_message_free(rmobl_ptt *ptt) {
    for (int i = 0; i < MESSAGE_LINKS; ++i) {
        ptt->links[i].pending = NULL;
        release(ptt, &ptt->links[i]);
    }
    for (int i = 0; i < INBOX_SIZE; ++i) {
        free(ptt->inbox[i].data);
    }
}

int rmobl_ptt_messaging_start(rmobl_ptt *ptt, const uint8_t *app_data, size_t size) {
    if (ptt == NULL || ptt->messaging || (app_data == NULL && size != 0) ||
        rnc_node_add_destination(ptt->node, &ptt->identity, message_name, app_data, size,
                                 ptt->message_destination) != RNC_OK ||
        rnc_node_set_proof_strategy(ptt->node, ptt->message_destination,
                                    RNC_PROVE_ALL) != RNC_OK) {
        return 0;
    }
    ptt->messaging = 1;
    return 1;
}

int rmobl_ptt_messaging_destination(const rmobl_ptt *ptt,
                                    uint8_t destination[RMOBL_DESTINATION_SIZE]) {
    if (ptt == NULL || destination == NULL || !ptt->messaging) {
        return 0;
    }
    memcpy(destination, ptt->message_destination, RMOBL_DESTINATION_SIZE);
    return 1;
}

int rmobl_ptt_messaging_announce(rmobl_ptt *ptt, uint64_t unix_seconds, uint64_t now_ms) {
    if (ptt == NULL || !ptt->messaging ||
        rnc_node_announce(ptt->node, ptt->message_destination, unix_seconds, now_ms) != RNC_OK) {
        return 0;
    }
    rmobl_ptt_pump(ptt, unix_seconds, now_ms);
    return 1;
}

/* Opens a link to send what one packet cannot hold. */
static int send_over_link(rmobl_ptt *ptt, const rnc_route *route, const uint8_t *message,
                          size_t size, uint64_t now_ms) {
    message_link *entry = &ptt->links[OUTBOUND];
    if (entry->link != NULL || (entry->outgoing = malloc(size)) == NULL) {
        return 0;
    }
    memcpy(entry->outgoing, message, size);
    entry->outgoing_size = size;
    entry->link = rnc_link_new(rmobl_random, NULL);
    if (entry->link == NULL) {
        free(entry->outgoing);
        entry->outgoing = NULL;
        return 0;
    }
    if (rnc_link_configure_establishment(entry->link, route->hops,
                                         rmobl_ptt_first_hop_ms(ptt)) != RNC_OK ||
        rnc_link_open(entry->link, &route->announce, now_ms) != RNC_OK ||
        rnc_link_address(entry->link, entry->id) != RNC_OK ||
        rnc_node_bind_link_on(ptt->node, entry->id, route->interface_id) != RNC_OK ||
        (entry->resource = rnc_resource_new(entry->link, RMOBL_MESSAGE_CAPACITY,
                                            rmobl_random, NULL)) == NULL) {
        release(ptt, entry);
        return 0;
    }
    return 1;
}

int rmobl_ptt_message_send(rmobl_ptt *ptt, const uint8_t *message, size_t size, uint32_t *id,
                           uint64_t unix_seconds, uint64_t now_ms) {
    rnc_route route;
    pending_message *pending = NULL;
    uint64_t timeout;
    if (ptt == NULL || message == NULL || id == NULL || !ptt->messaging ||
        size <= RMOBL_DESTINATION_SIZE || size > RMOBL_MESSAGE_CAPACITY) {
        return 0;
    }
    for (int i = 0; i < PENDING_SIZE && pending == NULL; ++i) {
        if (ptt->pending[i].id == 0) {
            pending = &ptt->pending[i];
        }
    }
    if (pending == NULL) {
        return 0;
    }
    if (rnc_node_lookup(ptt->node, message, now_ms, &route) != RNC_OK) {
        (void)rnc_node_request_path(ptt->node, message, now_ms);
        rmobl_ptt_pump(ptt, unix_seconds, now_ms);
        return 0;
    }
    /* There and back, with the same allowance for each hop as a link has. */
    timeout = 2 * rmobl_ptt_first_hop_ms(ptt) + 6000u * (route.hops > 0 ? route.hops : 1);
    if (size - RMOBL_DESTINATION_SIZE <= RNC_SINGLE_MDU) {
        if (rnc_node_send_single(ptt->node, message, message + RMOBL_DESTINATION_SIZE,
                                 size - RMOBL_DESTINATION_SIZE, timeout, unix_seconds, now_ms,
                                 pending->hash) != RNC_OK) {
            return 0;
        }
    } else {
        if (!send_over_link(ptt, &route, message, size, now_ms)) {
            return 0;
        }
        memset(pending->hash, 0, sizeof(pending->hash));
        ptt->links[OUTBOUND].pending = pending;
    }
    *id = pending->id = ++ptt->last_message_id;
    rmobl_ptt_pump(ptt, unix_seconds, now_ms);
    return 1;
}

int rmobl_ptt_message_take(rmobl_ptt *ptt, uint8_t *message, size_t capacity, size_t *size) {
    received_message *entry;
    if (ptt == NULL || message == NULL || size == NULL || ptt->inbox_count == 0) {
        return 0;
    }
    entry = &ptt->inbox[ptt->inbox_first];
    if (capacity < entry->size) {
        return 0;
    }
    memcpy(message, entry->data, entry->size);
    *size = entry->size;
    free(entry->data);
    entry->data = NULL;
    ptt->inbox_first = (ptt->inbox_first + 1) % INBOX_SIZE;
    ptt->inbox_count--;
    return 1;
}

int rmobl_ptt_messaging_stamp_material(const rmobl_ptt *ptt,
                                       uint8_t material[RMOBL_STAMP_MATERIAL_SIZE]) {
    return ptt != NULL && material != NULL && ptt->messaging &&
           rnc_node_destination_stamp_material(ptt->node, ptt->message_destination,
                                               material) == RNC_OK;
}

int rmobl_ptt_messaging_set_stamp(rmobl_ptt *ptt, const uint8_t stamp[RMOBL_STAMP_SIZE]) {
    return ptt != NULL && stamp != NULL && ptt->messaging &&
           rnc_node_set_stamp_emission(ptt->node, 0, RMOBL_STAMP_COST) == RNC_OK &&
           rnc_node_set_destination_stamp(ptt->node, ptt->message_destination, stamp) == RNC_OK;
}

int rmobl_ptt_message_sign(const rmobl_ptt *ptt, const uint8_t *data, size_t size,
                           uint8_t signature[RMOBL_SIGNATURE_SIZE]) {
    return ptt != NULL && data != NULL && signature != NULL &&
           rnc_identity_sign(&ptt->identity, data, size, signature) == RNC_OK;
}

int rmobl_ptt_message_verify(rmobl_ptt *ptt, const uint8_t sender[RMOBL_DESTINATION_SIZE],
                             const uint8_t *data, size_t size,
                             const uint8_t signature[RMOBL_SIGNATURE_SIZE],
                             uint64_t unix_seconds, uint64_t now_ms) {
    rnc_announce announce;
    if (ptt == NULL || sender == NULL || data == NULL || signature == NULL) {
        return 0;
    }
    if (rnc_node_recall(ptt->node, sender, &announce) != RNC_OK) {
        (void)rnc_node_request_path(ptt->node, sender, now_ms);
        rmobl_ptt_pump(ptt, unix_seconds, now_ms);
        return -1;
    }
    return rnc_identity_verify(&announce.identity, data, size, signature) == RNC_OK;
}

int rmobl_sha256(const uint8_t *data, size_t size, uint8_t digest[32]) {
    return digest != NULL && rnc_hash(data, size, digest) == RNC_OK;
}

int rmobl_ptt_message_address_of(const rmobl_ptt *ptt,
                                 const uint8_t destination[RMOBL_DESTINATION_SIZE],
                                 uint8_t address[RMOBL_DESTINATION_SIZE]) {
    rnc_announce announce;
    uint8_t name_hash[10];
    return ptt != NULL && destination != NULL && address != NULL &&
           rnc_node_recall(ptt->node, destination, &announce) == RNC_OK &&
           rnc_destination_hash(message_name, &announce.identity, name_hash, address) == RNC_OK;
}
