#include "node_bridge.h"
#include "node_random.h"

#include <reticulum_c/rnc.h>
#include <stdlib.h>
#include <string.h>
#if !defined(__ANDROID__) && !defined(__APPLE__)
#include <unistd.h>
#endif

static const char *const destination_name = "rmobl.node";
static rnc_identity identity;
static int started;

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

int rmobl_node_start(void) {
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
    if (!started || packet == NULL ||
        rnc_announce_create(&identity, destination_name, NULL, 0, unix_seconds,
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
