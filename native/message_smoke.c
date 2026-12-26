/* Private messages between two instances joined by a transport node. */
#include "ptt_bridge.h"

#include <reticulum_c/rnc_node.h>
#include <reticulum_c/rnc_resource.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(expression) do { \
    if (!(expression)) { \
        fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #expression); \
        exit(EXIT_FAILURE); \
    } \
} while (0)

#define ENDS 2
#define UNIX_SECONDS 1700000000u
enum { ALICE, BOB };

typedef struct end {
    rmobl_ptt *ptt;
    uint8_t destination[RMOBL_DESTINATION_SIZE];
    uint8_t compact[RMOBL_DESTINATION_SIZE];
    int messages, delivered, failed;
    int kind; /* of the last message taken */
    uint32_t last_id;
    uint8_t message[RMOBL_MESSAGE_CAPACITY];
    size_t message_size;
    int linked, incoming, unlinked, payloads;
} end;

static end ends[ENDS];
static rnc_node *relay;
static uint64_t now = 1000;
/* Whether the relay passes anything on. */
static int cut;

static rnc_result fixture_random(void *context, uint8_t *output, size_t size) {
    uint8_t *next = context;
    for (size_t i = 0; i < size; ++i) {
        output[i] = (*next)++;
    }
    return RNC_OK;
}

/* Another implementation writing to us, as a stock client does: one link,
 * which carries packets or a compressed transfer. */
#define PEER_INTERFACE (ENDS + 1)

static struct {
    rnc_identity identity;
    rnc_node *node;
    rnc_link *link;
    rnc_resource *resource;
    uint8_t destination[16], link_id[16], sent_hash[32];
    int active, completed, proofs;
    rnc_identity recipient;
    uint8_t random_state;
} peer;

static void relay_input(uint32_t interface_id, const rnc_packet *packet) {
    (void)rnc_node_input(relay, interface_id, packet, UNIX_SECONDS, now);
}

static int drain_peer(void) {
    static rnc_node_event node_event;
    static rnc_link_event link_event;
    static rnc_resource_event resource_event;
    int moved = 0;
    if (peer.node == NULL) {
        return 0;
    }
    while (peer.link != NULL && rnc_link_poll(peer.link, &link_event) == RNC_OK) {
        moved = 1;
        if (link_event.type == RNC_LINK_SEND) {
            (void)rnc_node_send(peer.node, &link_event.packet, UNIX_SECONDS, now);
        } else if (link_event.type == RNC_LINK_ACTIVE) {
            peer.active = 1;
        } else if (link_event.type == RNC_LINK_PACKET ||
                   link_event.type == RNC_LINK_RESOURCE_PACKET) {
            (void)rnc_resource_input(peer.resource, &link_event, now);
        }
    }
    while (peer.resource != NULL &&
           rnc_resource_poll(peer.resource, &resource_event) == RNC_OK) {
        moved = 1;
        peer.completed += resource_event.type == RNC_RESOURCE_COMPLETE;
    }
    while (rnc_node_poll(peer.node, &node_event) == RNC_OK) {
        const rnc_packet *packet = &node_event.packet;
        moved = 1;
        if (node_event.type == RNC_NODE_SEND) {
            relay_input(PEER_INTERFACE, packet);
        } else if (node_event.type == RNC_NODE_LOCAL && peer.link != NULL &&
                   memcmp(packet->destination, peer.link_id, 16) == 0) {
            /* The proof of a packet: its hash, signed by the recipient. */
            if ((packet->flags & 3u) == RNC_PROOF && packet->context == 0) {
                CHECK(packet->data_size == 96);
                CHECK(memcmp(packet->data, peer.sent_hash, 32) == 0);
                CHECK(rnc_identity_verify(&peer.recipient, packet->data, 32,
                                          packet->data + 32) == RNC_OK);
                peer.proofs++;
            } else {
                (void)rnc_link_input(peer.link, packet, now);
            }
        }
    }
    return moved;
}

static void drain(void) {
    int moved = 1;
    while (moved) {
        moved = drain_peer();
        for (int i = 0; i < ENDS; ++i) {
            uint8_t data[RMOBL_PACKET_CAPACITY];
            size_t size;
            int type;
            end *e = &ends[i];
            while ((type = rmobl_ptt_next(e->ptt, data, sizeof(data), &size)) != RMOBL_PTT_NONE) {
                moved = 1;
                if (type == RMOBL_PTT_SEND && !cut) {
                    rnc_packet packet;
                    CHECK(rnc_packet_decode(data, size, &packet) == RNC_OK);
                    (void)rnc_node_input(relay, (uint32_t)i + 1, &packet, UNIX_SECONDS, now);
                } else if (type == RMOBL_PTT_LINKED) {
                    e->linked++;
                } else if (type == RMOBL_PTT_INCOMING) {
                    e->incoming++;
                } else if (type == RMOBL_PTT_UNLINKED) {
                    e->unlinked++;
                } else if (type == RMOBL_PTT_PAYLOAD) {
                    e->payloads++;
                } else if (type == RMOBL_PTT_MESSAGE) {
                    CHECK(size == 1);
                    e->kind = data[0];
                    CHECK(rmobl_ptt_message_take(e->ptt, e->message, sizeof(e->message),
                                                 &e->message_size) == 1);
                    e->messages++;
                } else if (type == RMOBL_PTT_DELIVERED || type == RMOBL_PTT_FAILED) {
                    CHECK(size == 4);
                    e->last_id = (uint32_t)data[0] << 24 | (uint32_t)data[1] << 16 |
                                 (uint32_t)data[2] << 8 | data[3];
                    if (type == RMOBL_PTT_DELIVERED) {
                        e->delivered++;
                    } else {
                        e->failed++;
                    }
                }
            }
        }
        rnc_node_event event;
        while (rnc_node_poll(relay, &event) == RNC_OK) {
            if (event.type != RNC_NODE_SEND) {
                continue;
            }
            uint8_t wire[RNC_MAX_FRAME];
            size_t size;
            CHECK(rnc_packet_encode(&event.packet, wire, sizeof(wire), &size) == RNC_OK);
            moved = 1;
            if (event.interface_id == PEER_INTERFACE) {
                (void)rnc_node_input(peer.node, 1, &event.packet, UNIX_SECONDS, now);
                continue;
            }
            CHECK(event.interface_id >= 1 && event.interface_id <= ENDS);
            (void)rmobl_ptt_input(ends[event.interface_id - 1].ptt, wire, size,
                                  UNIX_SECONDS, now);
        }
    }
}

static void run(uint64_t milliseconds) {
    for (uint64_t passed = 0; passed < milliseconds; passed += 100) {
        now += 100;
        CHECK(rnc_node_tick(relay, UNIX_SECONDS, now) == RNC_OK);
        for (int i = 0; i < ENDS; ++i) {
            CHECK(rmobl_ptt_tick(ends[i].ptt, UNIX_SECONDS, now) == 1);
        }
        if (peer.node != NULL) {
            (void)rnc_node_tick(peer.node, UNIX_SECONDS, now);
        }
        if (peer.link != NULL) {
            (void)rnc_link_tick(peer.link, now);
            (void)rnc_resource_tick(peer.resource, now);
            (void)rnc_resource_pump(peer.resource, now);
        }
        drain();
    }
}

/* A message of size bytes from one end to the other. Only its addresses mean
 * anything to the bridge. */
static void compose(uint8_t *message, size_t size, int from, int to) {
    CHECK(size >= 2 * RMOBL_DESTINATION_SIZE);
    memcpy(message, ends[to].destination, RMOBL_DESTINATION_SIZE);
    memcpy(message + RMOBL_DESTINATION_SIZE, ends[from].destination, RMOBL_DESTINATION_SIZE);
    for (size_t i = 2 * RMOBL_DESTINATION_SIZE; i < size; ++i) {
        message[i] = (uint8_t)(i * 7);
    }
}

/* What cannot arrive is reported as failed, once. */
static void lose(size_t size) {
    static uint8_t message[RMOBL_MESSAGE_CAPACITY];
    const int received = ends[BOB].messages, delivered = ends[ALICE].delivered;
    const int failed = ends[ALICE].failed;
    uint32_t id = 0;
    compose(message, size, ALICE, BOB);
    cut = 1;
    CHECK(rmobl_ptt_message_send(ends[ALICE].ptt, message, size, &id, UNIX_SECONDS, now) == 1);
    run(200000);
    cut = 0;
    CHECK(ends[ALICE].failed == failed + 1);
    CHECK(ends[ALICE].last_id == id);
    CHECK(ends[ALICE].delivered == delivered);
    CHECK(ends[BOB].messages == received);
}

static void exchange(int from, int to, size_t size) {
    const int failed = ends[from].failed;
    static uint8_t message[RMOBL_MESSAGE_CAPACITY];
    const int received = ends[to].messages, delivered = ends[from].delivered;
    uint32_t id = 0;
    compose(message, size, from, to);
    CHECK(rmobl_ptt_message_send(ends[from].ptt, message, size, &id, UNIX_SECONDS, now) == 1);
    run(20000);
    CHECK(ends[to].messages == received + 1);
    CHECK(ends[to].message_size == size);
    CHECK(memcmp(ends[to].message, message, size) == 0);
    CHECK(ends[from].delivered == delivered + 1);
    CHECK(ends[from].last_id == id);
    CHECK(ends[from].failed == failed);
}

/* An rmobl.pm message: in one packet it says who sent it and is signed, and
 * over a link the identified sender is named and nothing else is added. */
static void compact_exchange(int from, int to, size_t body) {
    static uint8_t message[RMOBL_MESSAGE_CAPACITY];
    const size_t signed_size = RMOBL_DESTINATION_SIZE + RMOBL_SIGNATURE_SIZE;
    const size_t size = RMOBL_DESTINATION_SIZE + signed_size + body;
    const int received = ends[to].messages, delivered = ends[from].delivered;
    const uint8_t *bytes = message + RMOBL_DESTINATION_SIZE;
    uint32_t id = 0;
    memcpy(message, ends[to].compact, RMOBL_DESTINATION_SIZE);
    memcpy(message + RMOBL_DESTINATION_SIZE, ends[from].destination, RMOBL_DESTINATION_SIZE);
    for (size_t i = 2 * RMOBL_DESTINATION_SIZE; i < size; ++i) {
        message[i] = (uint8_t)(i * 11);
    }
    CHECK(rmobl_ptt_compact_send(ends[from].ptt, message, size, &id, UNIX_SECONDS, now) == 1);
    run(20000);
    CHECK(ends[to].messages == received + 1);
    CHECK(ends[from].delivered == delivered + 1 && ends[from].last_id == id);
    if (signed_size + body <= 383) {
        CHECK(ends[to].kind == RMOBL_MESSAGE_COMPACT_SIGNED);
        CHECK(ends[to].message_size == signed_size + body);
        CHECK(memcmp(ends[to].message, bytes, signed_size + body) == 0);
    } else {
        CHECK(ends[to].kind == RMOBL_MESSAGE_COMPACT_IDENTIFIED);
        CHECK(ends[to].message_size == RMOBL_DESTINATION_SIZE + body);
        CHECK(memcmp(ends[to].message, ends[from].destination, RMOBL_DESTINATION_SIZE) == 0);
        CHECK(memcmp(ends[to].message + RMOBL_DESTINATION_SIZE, bytes + signed_size,
                     body) == 0);
    }
}

static void compact_messages(void) {
    uint8_t found[RMOBL_DESTINATION_SIZE], unheard[RMOBL_DESTINATION_SIZE] = {7};
    uint8_t material[RMOBL_STAMP_MATERIAL_SIZE];
    for (int i = 0; i < ENDS; ++i) {
        CHECK(rmobl_ptt_compact_destination(ends[i].ptt, ends[i].compact) == 1);
        CHECK(memcmp(ends[i].compact, ends[i].destination, RMOBL_DESTINATION_SIZE) != 0);
        CHECK(rmobl_ptt_compact_stamp_material(ends[i].ptt, material) == 1);
        CHECK(memcmp(material, ends[i].compact, RMOBL_DESTINATION_SIZE) == 0);
        CHECK(rmobl_ptt_compact_announce(ends[i].ptt, UNIX_SECONDS, now) == 1);
        run(5000);
    }
    /* Someone known by their messaging address can be written to compactly. */
    CHECK(rmobl_ptt_compact_address_of(ends[ALICE].ptt, ends[BOB].destination, found,
                                       UNIX_SECONDS, now) == 1);
    CHECK(memcmp(found, ends[BOB].compact, sizeof(found)) == 0);
    CHECK(rmobl_ptt_compact_address_of(ends[ALICE].ptt, unheard, found,
                                       UNIX_SECONDS, now) == 0);
    run(1000);

    compact_exchange(ALICE, BOB, 5);
    compact_exchange(BOB, ALICE, 383 - 80);
    compact_exchange(ALICE, BOB, 383 - 80 + 1);
    compact_exchange(BOB, ALICE, 3000);
    exchange(ALICE, BOB, 200);
    CHECK(ends[BOB].kind == RMOBL_MESSAGE_LXMF);
}

static void disconnect_peer(void) {
    rnc_resource_free(peer.resource);
    peer.resource = NULL;
    rnc_link_free(peer.link);
    peer.link = NULL;
    peer.active = 0;
    rnc_node_free(peer.node);
    peer.node = NULL;
    CHECK(rnc_node_remove_interface(relay, PEER_INTERFACE) == RNC_OK);
}

static void connect_peer(const uint8_t to[RMOBL_DESTINATION_SIZE]) {
    static rnc_route route;
    peer.random_state = 201;
    CHECK(rnc_identity_generate(&peer.identity, fixture_random, &peer.random_state) == RNC_OK);
    peer.node = rnc_node_new(&peer.identity, 0, fixture_random, &peer.random_state);
    CHECK(peer.node != NULL);
    CHECK(rnc_node_add_interface(peer.node, 1, 10000000) == RNC_OK);
    CHECK(rnc_node_add_interface(relay, PEER_INTERFACE, 10000000) == RNC_OK);
    CHECK(rnc_node_request_path(peer.node, to, now) == RNC_OK);
    run(10000);
    CHECK(rnc_node_lookup(peer.node, to, now, &route) == RNC_OK);
    peer.recipient = route.announce.identity;
    peer.link = rnc_link_new(fixture_random, &peer.random_state);
    CHECK(rnc_link_open(peer.link, &route.announce, now) == RNC_OK);
    CHECK(rnc_link_address(peer.link, peer.link_id) == RNC_OK);
    CHECK(rnc_node_bind_link_on(peer.node, peer.link_id, 1) == RNC_OK);
    peer.resource = rnc_resource_new(peer.link, RMOBL_MESSAGE_CAPACITY, fixture_random,
                                     &peer.random_state);
    CHECK(peer.resource != NULL);
    run(3000);
    CHECK(peer.active);
}

static void from_a_stock_client(void) {
    static uint8_t message[2000];
    const rnc_resource_options compressed = {1, NULL, 0, NULL, 0};
    int received = ends[BOB].messages;
    connect_peer(ends[BOB].destination);

    /* A short message is one packet over the link, and is proved. */
    memcpy(message, ends[BOB].destination, RMOBL_DESTINATION_SIZE);
    for (size_t i = RMOBL_DESTINATION_SIZE; i < sizeof(message); ++i) {
        message[i] = (uint8_t)(i % 13);
    }
    CHECK(rnc_link_send_packet_hashed(peer.link, 0, message, 200, now,
                                      peer.sent_hash) == RNC_OK);
    run(2000);
    CHECK(ends[BOB].messages == received + 1 && ends[BOB].message_size == 200);
    CHECK(memcmp(ends[BOB].message, message, 200) == 0);
    CHECK(peer.proofs == 1);

    /* A compressed transfer is taken too. */
    CHECK(rnc_resource_send(peer.resource, message, sizeof(message), &compressed, now) == RNC_OK);
    run(10000);
    CHECK(ends[BOB].messages == received + 2);
    CHECK(ends[BOB].message_size == sizeof(message));
    CHECK(memcmp(ends[BOB].message, message, sizeof(message)) == 0);
    CHECK(peer.completed == 1);

    /* One addressed to someone else is not. */
    message[0] ^= 1;
    CHECK(rnc_link_send_packet_hashed(peer.link, 0, message, 200, now,
                                      peer.sent_hash) == RNC_OK);
    run(2000);
    CHECK(ends[BOB].messages == received + 2);

    disconnect_peer();

    /* Over rmobl.pm, a sender who has not said who they are is not heard. */
    received = ends[BOB].messages;
    connect_peer(ends[BOB].compact);
    CHECK(rnc_link_send_packet_hashed(peer.link, 0, message, 200, now,
                                      peer.sent_hash) == RNC_OK);
    run(2000);
    CHECK(ends[BOB].messages == received);
    disconnect_peer();
}

/* A recipient can tell who signed. */
static void signatures(void) {
    static const uint8_t abc[] = {'a', 'b', 'c'};
    static const uint8_t abc_digest[32] = {
        0xba, 0x78, 0x16, 0xbf, 0x8f, 0x01, 0xcf, 0xea, 0x41, 0x41, 0x40,
        0xde, 0x5d, 0xae, 0x22, 0x23, 0xb0, 0x03, 0x61, 0xa3, 0x96, 0x17,
        0x7a, 0x9c, 0xb4, 0x10, 0xff, 0x61, 0xf2, 0x00, 0x15, 0xad};
    uint8_t digest[32], signature[RMOBL_SIGNATURE_SIZE];
    uint8_t stranger[RMOBL_DESTINATION_SIZE] = {9, 9, 9};
    CHECK(rmobl_sha256(abc, sizeof(abc), digest) == 1);
    CHECK(memcmp(digest, abc_digest, sizeof(digest)) == 0);

    CHECK(rmobl_ptt_message_sign(ends[ALICE].ptt, digest, sizeof(digest), signature) == 1);
    CHECK(rmobl_ptt_message_verify(ends[BOB].ptt, ends[ALICE].destination, digest,
                                   sizeof(digest), signature, UNIX_SECONDS, now) == 1);
    CHECK(rmobl_ptt_message_verify(ends[BOB].ptt, ends[BOB].destination, digest,
                                   sizeof(digest), signature, UNIX_SECONDS, now) != 1);
    signature[0] ^= 1;
    CHECK(rmobl_ptt_message_verify(ends[BOB].ptt, ends[ALICE].destination, digest,
                                   sizeof(digest), signature, UNIX_SECONDS, now) == 0);
    CHECK(rmobl_ptt_message_verify(ends[BOB].ptt, stranger, digest, sizeof(digest),
                                   signature, UNIX_SECONDS, now) == -1);
    drain();
}

/* A network that passes on only stamped announces. */
static void stamped_network(void) {
    static const uint8_t stamps[ENDS][RMOBL_STAMP_SIZE] = {
        {0xee, 0xf3, 0x37, 0x72, 0x2a, 0x02, 0xde, 0x12, 0x12, 0xf7, 0x92, 0x40, 0x32, 0x9b},
        {0xb6, 0x1b, 0xaa, 0x6f, 0xb7, 0xd6, 0xeb, 0x8e, 0x83, 0xaf, 0x56, 0x4e, 0x23, 0x2a}};
    uint8_t random_state = 101, material[RMOBL_STAMP_MATERIAL_SIZE], message[100];
    rnc_identity transport;
    rnc_stamp_policy policy;
    uint32_t id;
    memset(ends, 0, sizeof(ends));
    CHECK(rnc_identity_generate(&transport, fixture_random, &random_state) == RNC_OK);
    relay = rnc_node_new(&transport, 1, fixture_random, &random_state);
    CHECK(relay != NULL && rnc_node_stamp_policy(relay, &policy) == RNC_OK);
    policy.enforce_announces = 1;
    CHECK(rnc_node_set_stamp_policy(relay, &policy) == RNC_OK);
    for (int i = 0; i < ENDS; ++i) {
        uint8_t key[RMOBL_PTT_KEY_SIZE];
        for (int k = 0; k < RMOBL_PTT_KEY_SIZE; ++k) {
            key[k] = (uint8_t)(i * RMOBL_PTT_KEY_SIZE + k);
        }
        CHECK(rnc_node_add_interface(relay, (uint32_t)i + 1, 10000000) == RNC_OK);
        ends[i].ptt = rmobl_ptt_create(key, 0);
        CHECK(ends[i].ptt != NULL);
        CHECK(rmobl_ptt_messaging_start(ends[i].ptt, NULL, 0) == 1);
        CHECK(rmobl_ptt_messaging_destination(ends[i].ptt, ends[i].destination) == 1);
        CHECK(rmobl_ptt_messaging_stamp_material(ends[i].ptt, material) == 1);
        CHECK(memcmp(material, ends[i].destination, RMOBL_DESTINATION_SIZE) == 0);
    }
    CHECK(rmobl_ptt_messaging_set_stamp(ends[BOB].ptt, stamps[ALICE]) == 0);
    for (int i = 0; i < ENDS; ++i) {
        CHECK(rmobl_ptt_messaging_set_stamp(ends[i].ptt, stamps[i]) == 1);
        CHECK(rmobl_ptt_messaging_announce(ends[i].ptt, UNIX_SECONDS, now) == 1);
        run(5000);
    }
    compose(message, sizeof(message), ALICE, BOB);
    CHECK(rmobl_ptt_message_send(ends[ALICE].ptt, message, sizeof(message), &id,
                                 UNIX_SECONDS, now) == 1);
    run(5000);
    CHECK(ends[BOB].messages == 1 && ends[ALICE].delivered == 1);

    for (int i = 0; i < ENDS; ++i) {
        rmobl_ptt_free(ends[i].ptt);
    }
    rnc_node_free(relay);
    rnc_identity_clear(&transport);
}

int main(void) {
    uint8_t random_state = 7;
    rnc_identity transport;
    CHECK(rnc_identity_generate(&transport, fixture_random, &random_state) == RNC_OK);
    relay = rnc_node_new(&transport, 1, fixture_random, &random_state);
    CHECK(relay != NULL);
    for (int i = 0; i < ENDS; ++i) {
        uint8_t key[RMOBL_PTT_KEY_SIZE], expected[RMOBL_DESTINATION_SIZE];
        CHECK(rnc_node_add_interface(relay, (uint32_t)i + 1, 10000000) == RNC_OK);
        CHECK(rmobl_ptt_new_key(key) == 1);
        ends[i].ptt = rmobl_ptt_create(key, 0);
        CHECK(ends[i].ptt != NULL);
        /* Receiving starts at the address shown for the identity. */
        CHECK(rmobl_ptt_messaging_start(ends[i].ptt, (const uint8_t *)"name", 4) == 1);
        CHECK(rmobl_ptt_messaging_destination(ends[i].ptt, ends[i].destination) == 1);
        CHECK(rmobl_ptt_messaging_address(key, expected) == 1);
        CHECK(memcmp(expected, ends[i].destination, sizeof(expected)) == 0);
    }

    /* An unheard recipient cannot be written to. */
    uint8_t early[100];
    uint32_t id;
    compose(early, sizeof(early), ALICE, BOB);
    CHECK(rmobl_ptt_message_send(ends[ALICE].ptt, early, sizeof(early), &id,
                                 UNIX_SECONDS, now) == 0);
    run(1000);
    for (int i = 0; i < ENDS; ++i) {
        CHECK(rmobl_ptt_messaging_announce(ends[i].ptt, UNIX_SECONDS, now) == 1);
        run(5000);
    }

    /* A short message is one packet, and its arrival is confirmed. */
    exchange(ALICE, BOB, 200);
    exchange(BOB, ALICE, 120);

    /* The largest single packet, and the smallest message that needs a link. */
    exchange(ALICE, BOB, RMOBL_DESTINATION_SIZE + 383);
    exchange(ALICE, BOB, RMOBL_DESTINATION_SIZE + 384);
    /* Longer than one packet of any kind, and as long as is taken. */
    exchange(BOB, ALICE, 3000);
    exchange(ALICE, BOB, RMOBL_MESSAGE_CAPACITY);
    static const uint8_t oversize[RMOBL_MESSAGE_CAPACITY + 1];
    CHECK(rmobl_ptt_message_send(ends[ALICE].ptt, oversize, sizeof(oversize), &id,
                                 UNIX_SECONDS, now) == 0);

    /* Messages pass while the two are in a call, which carries on. */
    CHECK(rmobl_ptt_announce(ends[BOB].ptt, UNIX_SECONDS, now) == 1);
    run(5000);
    uint8_t voice[RMOBL_DESTINATION_SIZE];
    CHECK(rmobl_ptt_destination(ends[BOB].ptt, voice) == 1);
    CHECK(rmobl_ptt_call(ends[ALICE].ptt, voice, UNIX_SECONDS, now) == 1);
    run(3000);
    CHECK(ends[ALICE].linked == 1 && ends[BOB].incoming == 1);
    exchange(ALICE, BOB, 3000);
    exchange(BOB, ALICE, 200);
    CHECK(rmobl_ptt_send(ends[ALICE].ptt, (const uint8_t *)"x", 1, UNIX_SECONDS, now) == 1);
    run(1000);
    CHECK(ends[BOB].payloads == 1);
    CHECK(ends[ALICE].unlinked == 0 && ends[BOB].unlinked == 0);

    lose(200);
    lose(3000);
    /* The next ones get through. */
    exchange(ALICE, BOB, 200);
    exchange(ALICE, BOB, 3000);

    signatures();

    /* A peer heard at the address it is called at can be written to. */
    uint8_t found[RMOBL_DESTINATION_SIZE], unheard[RMOBL_DESTINATION_SIZE] = {7};
    CHECK(rmobl_ptt_message_address_of(ends[ALICE].ptt, voice, found) == 1);
    CHECK(memcmp(found, ends[BOB].destination, sizeof(found)) == 0);
    CHECK(rmobl_ptt_message_address_of(ends[ALICE].ptt, unheard, found) == 0);
    compact_messages();
    from_a_stock_client();

    for (int i = 0; i < ENDS; ++i) {
        rmobl_ptt_free(ends[i].ptt);
    }
    rnc_node_free(relay);
    rnc_identity_clear(&transport);
    stamped_network();
    return EXIT_SUCCESS;
}
