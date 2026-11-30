#include "hdlc_bridge.h"

#include <reticulum_c/rnc.h>
#include <stdlib.h>

_Static_assert(RMOBL_HDLC_PACKET_CAPACITY == RNC_MAX_FRAME, "frame size");
_Static_assert(RMOBL_HDLC_ENCODED_CAPACITY == RNC_HDLC_MAX, "encoded size");

struct rmobl_hdlc {
    rnc_hdlc state;
};

rmobl_hdlc *rmobl_hdlc_decoder_create(void) {
    return calloc(1, sizeof(rmobl_hdlc));
}

void rmobl_hdlc_decoder_free(rmobl_hdlc *decoder) {
    free(decoder);
}

size_t rmobl_hdlc_frame(const uint8_t *packet, size_t size, uint8_t *output,
                        size_t capacity) {
    size_t written = 0;
    return rnc_hdlc_encode(packet, size, output, capacity, &written) == RNC_OK ? written : 0;
}

size_t rmobl_hdlc_read(rmobl_hdlc *decoder, const uint8_t *input, size_t size,
                       size_t *consumed, uint8_t *packet, size_t capacity) {
    if (consumed == NULL) {
        return 0;
    }
    *consumed = 0;
    if (decoder == NULL || input == NULL || packet == NULL ||
        capacity < RMOBL_HDLC_PACKET_CAPACITY) {
        return 0;
    }
    while (*consumed < size) {
        size_t written = 0;
        /* Errors drop the frame; the decoder resumes at the next delimiter. */
        if (rnc_hdlc_feed(&decoder->state, input[(*consumed)++], packet, capacity,
                          &written) == RNC_OK) {
            return written;
        }
    }
    return 0;
}
