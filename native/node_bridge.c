#include "node_bridge.h"
#include "node_random.h"

#include <reticulum_c/rnc.h>
#include <reticulum_c/rnc_netstamp.h>
#include <stdlib.h>
#include <string.h>
#if !defined(__ANDROID__) && !defined(__APPLE__)
#include <unistd.h>
#endif

static const char *const destination_name = "rmobl.node";
static rnc_identity identity;
static int started;
static uint8_t node_stamp[RMOBL_STAMP_SIZE];
static int stamped;

/* The link request cost announced with a stamp: the reference's default. */
static const double link_cost = 12.5;

rnc_result rmobl_random(void *context, uint8_t *output, size_t size) {
    (void)context;
#if defined(__ANDROID__) || defined(__APPLE__)
    arc4random_buf(output, size);
#else
    while (size > 0) {
        /* getentropy accepts at most 256 bytes per call. */
        const size_t chunk = size < 256 ? size : 256;
        if (getentropy(output, chunk) != 0) {
            return RNC_CRYPTO;
        }
        output += chunk;
        size -= chunk;
    }
#endif
    return RNC_OK;
}

int rmobl_stamp_find(const uint8_t material[RMOBL_STAMP_MATERIAL_SIZE],
                     double cost, uint32_t max_attempts, uint8_t stamp[RMOBL_STAMP_SIZE]) {
    return material != NULL && stamp != NULL &&
           rnc_netstamp_find(material, RMOBL_STAMP_MATERIAL_SIZE, cost, rmobl_random, NULL,
                             max_attempts, stamp, NULL) == RNC_OK;
}

int rmobl_node_stamp_material(uint8_t material[RMOBL_STAMP_MATERIAL_SIZE]) {
    uint8_t name_hash[10], destination[RMOBL_DESTINATION_SIZE];
    if (!started || material == NULL ||
        rnc_destination_hash(destination_name, &identity, name_hash, destination) != RNC_OK) {
        return 0;
    }
    rnc_netstamp_announce_material(destination, identity.public_key, name_hash, material);
    return 1;
}

int rmobl_node_set_stamp(const uint8_t stamp[RMOBL_STAMP_SIZE]) {
    uint8_t material[RMOBL_STAMP_MATERIAL_SIZE];
    if (stamp == NULL || !rmobl_node_stamp_material(material) ||
        !rnc_netstamp_valid(material, sizeof(material), stamp, RMOBL_STAMP_SIZE,
                            RMOBL_STAMP_COST)) {
        return 0;
    }
    memcpy(node_stamp, stamp, sizeof(node_stamp));
    stamped = 1;
    return 1;
}

int rmobl_node_start(void) {
    stamped = 0;
    rnc_identity_clear(&identity);
    started = rnc_identity_generate(&identity, rmobl_random, NULL) == RNC_OK;
    return started;
}

int rmobl_node_destination(uint8_t destination[RMOBL_DESTINATION_SIZE]) {
    uint8_t name_hash[10];
    return started && destination != NULL &&
           rnc_destination_hash(destination_name, &identity, name_hash, destination) == RNC_OK;
}

size_t rmobl_node_announce(uint32_t unix_seconds, uint8_t *packet, size_t capacity) {
    rnc_packet announce;
    size_t written = 0;
    uint8_t extension[RNC_NETSTAMP_EXT_SIZE];
    if (!started || packet == NULL ||
        (stamped && rnc_netstamp_ext_build(node_stamp, link_cost, extension) != RNC_OK) ||
        rnc_announce_create(&identity, destination_name, stamped ? extension : NULL,
                            stamped ? sizeof(extension) : 0, unix_seconds,
                            rmobl_random, NULL, &announce) != RNC_OK ||
        rnc_packet_encode(&announce, packet, capacity, &written) != RNC_OK) {
        return 0;
    }
    return written;
}

int rmobl_node_read_announce(const uint8_t *packet, size_t size,
                             uint8_t destination[RMOBL_DESTINATION_SIZE]) {
    rnc_packet decoded;
    rnc_announce announce;
    if (packet == NULL || destination == NULL ||
        rnc_packet_decode(packet, size, &decoded) != RNC_OK ||
        rnc_announce_verify(&decoded, &announce) != RNC_OK) {
        return 0;
    }
    memcpy(destination, announce.destination, RMOBL_DESTINATION_SIZE);
    return 1;
}
