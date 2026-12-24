/* Two push-to-talk instances joined by a transport node, as through rnsd. */
#include "ptt_bridge.h"

#include <reticulum_c/rnc_netstamp.h>
#include <reticulum_c/rnc_node.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(expression) do { \
    if (!(expression)) { \
        fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #expression); \
        exit(EXIT_FAILURE); \
    } \
} while (0)

#define ENDS 3
#define UNIX_SECONDS 1700000000u

typedef struct end {
    rmobl_ptt *ptt;
    uint8_t destination[RMOBL_DESTINATION_SIZE];
    /* What the instance has reported. */
    int peers[ENDS], here[ENDS], left[ENDS], linked, incoming, unlinked, payloads;
    uint8_t link_peer[RMOBL_DESTINATION_SIZE];
    uint8_t payload[RMOBL_PACKET_CAPACITY];
    size_t payload_size;
} end;

/* Stamps for the keys stamped_network uses. */
static const uint8_t stamps[ENDS][RMOBL_STAMP_SIZE] = {
    {0xba, 0xa8, 0xc6, 0xaa, 0x7f, 0x07, 0x2f, 0xa1, 0x3e, 0xb8, 0x2e, 0x84, 0xca, 0x28},
    {0x2d, 0xc6, 0xdd, 0xe0, 0x52, 0x39, 0x34, 0x8f, 0x46, 0x31, 0x68, 0x4a, 0xcc, 0xe4},
    {0xc6, 0xce, 0x31, 0xdc, 0x31, 0x07, 0xad, 0x5a, 0x9a, 0x82, 0x22, 0x77, 0x65, 0x30}};

static end ends[ENDS];
static rnc_node *relay;
static uint64_t now = 1000;

static rnc_result fixture_random(void *context, uint8_t *output, size_t size) {
    uint8_t *next = context;
    for (size_t i = 0; i < size; ++i) {
        output[i] = (*next)++;
    }
    return RNC_OK;
}

static void to_relay(uint32_t interface_id, const uint8_t *wire, size_t size) {
    rnc_packet packet;
    CHECK(rnc_packet_decode(wire, size, &packet) == RNC_OK);
    /* The relay may reject duplicates and unknown destinations. */
    (void)rnc_node_input(relay, interface_id, &packet, UNIX_SECONDS, now);
}

/* Moves packets and records events until nothing is left in flight. */
static void drain(void) {
    int moved = 1;
    while (moved) {
        moved = 0;
        for (int i = 0; i < ENDS; ++i) {
            uint8_t data[RMOBL_PACKET_CAPACITY];
            size_t size;
            int type;
            end *e = &ends[i];
            while ((type = rmobl_ptt_next(e->ptt, data, sizeof(data), &size)) != RMOBL_PTT_NONE) {
                moved = 1;
                if (type == RMOBL_PTT_SEND) {
                    to_relay((uint32_t)i + 1, data, size);
                } else if (type == RMOBL_PTT_PEER || type == RMOBL_PTT_PEER_HERE ||
                           type == RMOBL_PTT_PEER_LEFT) {
                    CHECK(size == RMOBL_DESTINATION_SIZE);
                    int *counts = type == RMOBL_PTT_PEER        ? e->peers
                                  : type == RMOBL_PTT_PEER_HERE ? e->here
                                                                : e->left;
                    for (int other = 0; other < ENDS; ++other) {
                        if (memcmp(data, ends[other].destination, size) == 0) {
                            counts[other]++;
                        }
                    }
                } else if (type == RMOBL_PTT_LINKED || type == RMOBL_PTT_INCOMING) {
                    CHECK(size == RMOBL_DESTINATION_SIZE);
                    if (type == RMOBL_PTT_LINKED) {
                        e->linked++;
                    } else {
                        e->incoming++;
                    }
                    memcpy(e->link_peer, data, size);
                } else if (type == RMOBL_PTT_UNLINKED) {
                    e->unlinked++;
                } else {
                    CHECK(type == RMOBL_PTT_PAYLOAD);
                    e->payloads++;
                    e->payload_size = size;
                    memcpy(e->payload, data, size);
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
            CHECK(event.interface_id >= 1 && event.interface_id <= ENDS);
            moved = 1;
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
        drain();
    }
}

/* Takes the one packet an instance wants sent, without delivering it. */
static size_t hold(int from, uint8_t wire[RMOBL_PACKET_CAPACITY]) {
    size_t size;
    CHECK(rmobl_ptt_next(ends[from].ptt, wire, RMOBL_PACKET_CAPACITY, &size) == RMOBL_PTT_SEND);
    return size;
}

static void tell(int from, int to, int presence) {
    CHECK(rmobl_ptt_tell(ends[from].ptt, ends[to].destination, presence, UNIX_SECONDS, now) == 1);
    run(1000);
}

static void talk(int from, int to, const char *text) {
    const int before = ends[to].payloads;
    CHECK(rmobl_ptt_send(ends[from].ptt, (const uint8_t *)text, strlen(text),
                         UNIX_SECONDS, now) == 1);
    run(500);
    CHECK(ends[to].payloads == before + 1);
    CHECK(ends[to].payload_size == strlen(text));
    CHECK(memcmp(ends[to].payload, text, strlen(text)) == 0);
}

/* Two instances with no relay, so that a test chooses what gets through. Each
 * pass moves what one wants sent, if to is not NULL, and counts ended links. */
static void pass(rmobl_ptt *from, rmobl_ptt *to, int *unlinked) {
    uint8_t data[RMOBL_PACKET_CAPACITY];
    size_t size;
    int type;
    while ((type = rmobl_ptt_next(from, data, sizeof(data), &size)) != RMOBL_PTT_NONE) {
        if (type == RMOBL_PTT_SEND && to != NULL) {
            (void)rmobl_ptt_input(to, data, size, UNIX_SECONDS, now);
        } else if (type == RMOBL_PTT_UNLINKED) {
            (*unlinked)++;
        }
    }
}

/* How long a half open link lasts, to the second, when the caller's request is
 * lost (answering 0) or everything the answerer sends is (answering 1). */
static unsigned gives_up_after(uint32_t bitrate, int answering) {
    rmobl_ptt *caller = rmobl_ptt_create(NULL, bitrate);
    rmobl_ptt *answerer = rmobl_ptt_create(NULL, bitrate);
    uint8_t destination[RMOBL_DESTINATION_SIZE];
    int caller_ended = 0, answerer_ended = 0;
    unsigned seconds = 0;
    CHECK(caller != NULL && answerer != NULL);
    CHECK(rmobl_ptt_destination(answerer, destination) == 1);
    CHECK(rmobl_ptt_announce(answerer, UNIX_SECONDS, now) == 1);
    for (int i = 0; i < 100; ++i) {
        now += 100;
        CHECK(rmobl_ptt_tick(answerer, UNIX_SECONDS, now) == 1);
        pass(answerer, caller, &answerer_ended);
    }
    pass(caller, NULL, &caller_ended);
    CHECK(rmobl_ptt_call(caller, destination, UNIX_SECONDS, now) == 1);
    pass(caller, answering ? answerer : NULL, &caller_ended);
    pass(answerer, NULL, &answerer_ended);
    while ((answering ? answerer_ended : caller_ended) == 0) {
        CHECK(seconds < 120);
        for (int i = 0; i < 10; ++i) {
            now += 100;
            CHECK(rmobl_ptt_tick(caller, UNIX_SECONDS, now) == 1);
            CHECK(rmobl_ptt_tick(answerer, UNIX_SECONDS, now) == 1);
            pass(caller, NULL, &caller_ended);
            pass(answerer, NULL, &answerer_ended);
        }
        seconds++;
    }
    rmobl_ptt_free(caller);
    rmobl_ptt_free(answerer);
    return seconds;
}

/* At 1200 bit/s one 500 byte packet adds 3.3 s to the 12 s for a direct link. */
static void link_timeouts(void) {
    unsigned seconds = gives_up_after(1200, 0);
    CHECK(seconds > 14 && seconds <= 17);
    seconds = gives_up_after(1200, 1);
    CHECK(seconds > 14 && seconds <= 17);
    /* A fast interface keeps the timeouts it had. */
    seconds = gives_up_after(0, 0);
    CHECK(seconds > 11 && seconds <= 13);
    seconds = gives_up_after(0, 1);
    CHECK(seconds > 29 && seconds <= 31);
}

/* RNS 1.6.2 requires stamps of the announces and path requests it passes on. */
static void stamped_network(void) {
    enum { ALICE, BOB, CAROL };
    uint8_t random_state = 101, material[RMOBL_STAMP_MATERIAL_SIZE], stamp[RMOBL_STAMP_SIZE];
    rnc_identity transport;
    rnc_stamp_policy policy;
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
        CHECK(rmobl_ptt_destination(ends[i].ptt, ends[i].destination) == 1);
    }

    /* A search finds a stamp of the cost asked for, within its attempts. */
    CHECK(rmobl_ptt_stamp_material(ends[ALICE].ptt, material) == 1);
    CHECK(memcmp(material, ends[ALICE].destination, RMOBL_DESTINATION_SIZE) == 0);
    CHECK(rmobl_stamp_find(material, 8.0, 0, stamp) == 1);
    CHECK(rnc_netstamp_valid(material, sizeof(material), stamp, sizeof(stamp), 8.0) == 1);
    CHECK(rmobl_stamp_find(material, RMOBL_STAMP_COST, 1, stamp) == 0);

    /* A stamp that is too weak, or another's, is refused. */
    CHECK(rmobl_ptt_set_stamp(ends[BOB].ptt, stamps[ALICE]) == 0);
    for (int i = 0; i < ENDS; ++i) {
        CHECK(rmobl_ptt_set_stamp(ends[i].ptt, stamps[i]) == 1);
    }

    /* Carol misses the announce, so must ask the network for a path. */
    CHECK(rmobl_ptt_announce(ends[BOB].ptt, UNIX_SECONDS, now) == 1);
    for (int i = 0; i < 300; ++i) { /* past the relay's rebroadcasts */
        uint8_t data[RMOBL_PACKET_CAPACITY];
        size_t size;
        int type;
        rnc_node_event event;
        now += 100;
        CHECK(rmobl_ptt_tick(ends[BOB].ptt, UNIX_SECONDS, now) == 1);
        while ((type = rmobl_ptt_next(ends[BOB].ptt, data, sizeof(data), &size)) != RMOBL_PTT_NONE) {
            CHECK(type == RMOBL_PTT_SEND);
            to_relay(BOB + 1, data, size);
        }
        CHECK(rnc_node_tick(relay, UNIX_SECONDS, now) == RNC_OK);
        while (rnc_node_poll(relay, &event) == RNC_OK) {
        }
    }
    CHECK(rmobl_ptt_call(ends[CAROL].ptt, ends[BOB].destination, UNIX_SECONDS, now) == 0);
    run(10000);
    CHECK(rmobl_ptt_call(ends[CAROL].ptt, ends[BOB].destination, UNIX_SECONDS, now) == 1);
    run(2000);
    CHECK(ends[CAROL].linked == 1 && ends[BOB].incoming == 1);

    for (int i = 0; i < ENDS; ++i) {
        rmobl_ptt_free(ends[i].ptt);
    }
    rnc_node_free(relay);
    rnc_identity_clear(&transport);
}

int main(void) {
    enum { ALICE, BOB, CAROL };
    uint8_t random_state = 7;
    rnc_identity transport;
    CHECK(rnc_identity_generate(&transport, fixture_random, &random_state) == RNC_OK);
    relay = rnc_node_new(&transport, 1, fixture_random, &random_state);
    CHECK(relay != NULL);
    for (int i = 0; i < ENDS; ++i) {
        CHECK(rnc_node_add_interface(relay, (uint32_t)i + 1, 10000000) == RNC_OK);
        ends[i].ptt = rmobl_ptt_create(NULL, 0);
        CHECK(ends[i].ptt != NULL);
        CHECK(rmobl_ptt_destination(ends[i].ptt, ends[i].destination) == 1);
    }
    CHECK(memcmp(ends[ALICE].destination, ends[BOB].destination, RMOBL_DESTINATION_SIZE) != 0);

    /* The messaging address of a known key, as stock Reticulum computes it. */
    static const uint8_t lxmf[RMOBL_DESTINATION_SIZE] = {
        0xfa, 0xe3, 0x21, 0xc4, 0x42, 0xe3, 0xc9, 0xbd,
        0xcd, 0x7a, 0x3e, 0x79, 0xd8, 0x50, 0xe0, 0x3c};
    uint8_t counting[RMOBL_PTT_KEY_SIZE], address[RMOBL_DESTINATION_SIZE];
    for (int i = 0; i < RMOBL_PTT_KEY_SIZE; ++i) {
        counting[i] = (uint8_t)i;
    }
    CHECK(rmobl_ptt_messaging_address(counting, address) == 1);
    CHECK(memcmp(address, lxmf, sizeof(address)) == 0);

    /* A saved key gives the same destination every time. */
    uint8_t key[RMOBL_PTT_KEY_SIZE], other_key[RMOBL_PTT_KEY_SIZE];
    uint8_t first[RMOBL_DESTINATION_SIZE], second[RMOBL_DESTINATION_SIZE];
    CHECK(rmobl_ptt_new_key(key) == 1 && rmobl_ptt_new_key(other_key) == 1);
    CHECK(memcmp(key, other_key, sizeof(key)) != 0);
    rmobl_ptt *saved = rmobl_ptt_create(key, 0);
    CHECK(saved != NULL && rmobl_ptt_destination(saved, first) == 1);
    rmobl_ptt_free(saved);
    saved = rmobl_ptt_create(key, 0);
    CHECK(saved != NULL && rmobl_ptt_destination(saved, second) == 1);
    rmobl_ptt_free(saved);
    CHECK(memcmp(first, second, sizeof(first)) == 0);
    CHECK(memcmp(first, ends[ALICE].destination, sizeof(first)) != 0);

    /* An unheard destination cannot be called, and nothing can be sent. */
    CHECK(rmobl_ptt_call(ends[ALICE].ptt, ends[BOB].destination, UNIX_SECONDS, now) == 0);
    CHECK(rmobl_ptt_send(ends[ALICE].ptt, (const uint8_t *)"x", 1, UNIX_SECONDS, now) == 0);
    run(1000);

    for (int i = 0; i < ENDS; ++i) {
        CHECK(rmobl_ptt_announce(ends[i].ptt, UNIX_SECONDS, now) == 1);
        run(2000);
    }
    run(10000);
    CHECK(ends[ALICE].peers[BOB] > 0 && ends[BOB].peers[ALICE] > 0);
    CHECK(ends[ALICE].peers[ALICE] == 0);

    CHECK(rmobl_ptt_call(ends[ALICE].ptt, ends[BOB].destination, UNIX_SECONDS, now) == 1);
    run(2000);
    CHECK(ends[ALICE].linked == 1 && ends[ALICE].incoming == 0);
    CHECK(ends[BOB].incoming == 1 && ends[BOB].linked == 0);
    CHECK(memcmp(ends[ALICE].link_peer, ends[BOB].destination, RMOBL_DESTINATION_SIZE) == 0);
    CHECK(memcmp(ends[BOB].link_peer, ends[ALICE].destination, RMOBL_DESTINATION_SIZE) == 0);

    talk(ALICE, BOB, "from alice");
    talk(BOB, ALICE, "from bob");

    /* A busy peer keeps its link; the new caller does not get one. */
    CHECK(rmobl_ptt_call(ends[CAROL].ptt, ends[BOB].destination, UNIX_SECONDS, now) == 1);
    run(40000);
    CHECK(ends[CAROL].linked == 0 && ends[CAROL].unlinked == 1);
    CHECK(ends[BOB].incoming == 1 && ends[BOB].unlinked == 0);
    talk(ALICE, BOB, "still linked");

    /* An idle link stays up through keepalives. */
    run(1200000);
    CHECK(ends[ALICE].unlinked == 0 && ends[BOB].unlinked == 0);
    talk(BOB, ALICE, "after idling");

    CHECK(rmobl_ptt_hang_up(ends[ALICE].ptt, UNIX_SECONDS, now) == 1);
    run(2000);
    CHECK(ends[ALICE].unlinked == 1 && ends[BOB].unlinked == 1);
    CHECK(rmobl_ptt_send(ends[BOB].ptt, (const uint8_t *)"x", 1, UNIX_SECONDS, now) == 0);

    /* The next caller is accepted. */
    CHECK(rmobl_ptt_call(ends[CAROL].ptt, ends[BOB].destination, UNIX_SECONDS, now) == 1);
    run(2000);
    CHECK(ends[CAROL].linked == 1 && ends[BOB].incoming == 2);
    talk(CAROL, BOB, "from carol");

    /* A message tells one peer that this one is there, or leaving. */
    tell(ALICE, BOB, RMOBL_PTT_HERE);
    tell(ALICE, BOB, RMOBL_PTT_HERE);
    CHECK(ends[BOB].here[ALICE] == 2 && ends[BOB].left[ALICE] == 0);
    CHECK(ends[CAROL].here[ALICE] == 0);
    tell(ALICE, BOB, RMOBL_PTT_LEAVING);
    CHECK(ends[BOB].left[ALICE] == 1 && ends[CAROL].left[ALICE] == 0);

    /* A message that arrives after a newer one is ignored. */
    uint8_t older[RMOBL_PACKET_CAPACITY], newer[RMOBL_PACKET_CAPACITY];
    CHECK(rmobl_ptt_tell(ends[ALICE].ptt, ends[BOB].destination, RMOBL_PTT_LEAVING,
                         UNIX_SECONDS, now) == 1);
    const size_t older_size = hold(ALICE, older);
    CHECK(rmobl_ptt_tell(ends[ALICE].ptt, ends[BOB].destination, RMOBL_PTT_HERE,
                         UNIX_SECONDS, now) == 1);
    const size_t newer_size = hold(ALICE, newer);
    to_relay(ALICE + 1, newer, newer_size);
    run(1000);
    to_relay(ALICE + 1, older, older_size);
    run(1000);
    CHECK(ends[BOB].here[ALICE] == 3 && ends[BOB].left[ALICE] == 1);

    /* Nothing can be told to a destination that has not been heard. */
    uint8_t stranger[RMOBL_DESTINATION_SIZE] = {1, 2, 3};
    CHECK(rmobl_ptt_tell(ends[ALICE].ptt, stranger, RMOBL_PTT_HERE, UNIX_SECONDS, now) == 0);
    CHECK(rmobl_ptt_tell(ends[ALICE].ptt, ends[BOB].destination, RMOBL_PTT_JOINING,
                         UNIX_SECONDS, now) == 0);
    run(30000);

    for (int i = 0; i < ENDS; ++i) {
        rmobl_ptt_free(ends[i].ptt);
    }
    rnc_node_free(relay);
    rnc_identity_clear(&transport);
    link_timeouts();
    stamped_network();
    return EXIT_SUCCESS;
}
