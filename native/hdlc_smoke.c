#include "hdlc_bridge.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(expression) do { \
    if (!(expression)) { \
        fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #expression); \
        exit(EXIT_FAILURE); \
    } \
} while (0)

static uint8_t packet[RMOBL_HDLC_PACKET_CAPACITY];
static uint8_t stream[3 * RMOBL_HDLC_ENCODED_CAPACITY];

int main(void) {
    static const uint8_t first[] = {0x01, 0x7e, 0x7d, 0x00};
    static const uint8_t second[] = {0x42};
    static const uint8_t escaped[] = {0x7e, 0x01, 0x7d, 0x5e, 0x7d, 0x5d, 0x00, 0x7e};

    const size_t a = rmobl_hdlc_frame(first, sizeof(first), stream, sizeof(stream));
    CHECK(a == sizeof(escaped) && memcmp(stream, escaped, a) == 0);
    const size_t b = rmobl_hdlc_frame(second, sizeof(second), stream + a, sizeof(stream) - a);
    CHECK(b == 3);
    CHECK(rmobl_hdlc_frame(first, sizeof(first), stream + a + b, 4) == 0);
    CHECK(rmobl_hdlc_frame(first, 0, stream + a + b, 16) == 0);

    rmobl_hdlc *decoder = rmobl_hdlc_decoder_create();
    CHECK(decoder != NULL);
    size_t consumed = 0;

    /* Two frames in one read come out one call at a time. */
    CHECK(rmobl_hdlc_read(decoder, stream, a + b, &consumed, packet, sizeof(packet)) ==
          sizeof(first));
    CHECK(consumed == a && memcmp(packet, first, sizeof(first)) == 0);
    CHECK(rmobl_hdlc_read(decoder, stream + a, b, &consumed, packet, sizeof(packet)) ==
          sizeof(second));
    CHECK(consumed == b && packet[0] == 0x42);

    /* A frame split across reads is joined. */
    CHECK(rmobl_hdlc_read(decoder, stream, 3, &consumed, packet, sizeof(packet)) == 0);
    CHECK(consumed == 3);
    CHECK(rmobl_hdlc_read(decoder, stream + 3, a - 3, &consumed, packet, sizeof(packet)) ==
          sizeof(first));

    /* An overlong frame is dropped and the next one still arrives. */
    memset(stream, 0x11, RMOBL_HDLC_PACKET_CAPACITY + 10);
    stream[0] = 0x7e;
    size_t length = RMOBL_HDLC_PACKET_CAPACITY + 10;
    length += rmobl_hdlc_frame(second, sizeof(second), stream + length,
                               sizeof(stream) - length);
    CHECK(rmobl_hdlc_read(decoder, stream, length, &consumed, packet, sizeof(packet)) == 1);
    CHECK(consumed == length && packet[0] == 0x42);

    CHECK(rmobl_hdlc_read(decoder, stream, length, &consumed, packet, 16) == 0);
    CHECK(consumed == 0);

    rmobl_hdlc_decoder_free(decoder);
    return EXIT_SUCCESS;
}
