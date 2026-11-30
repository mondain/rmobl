#include "opus_codec.h"

#include <reticulum_c/rnc_link.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(expression) do { \
    if (!(expression)) { \
        fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #expression); \
        exit(EXIT_FAILURE); \
    } \
} while (0)

/* Deterministic bytes for this in-process test only. */
static rnc_result fixture_random(void *context, uint8_t *output, size_t size) {
    uint8_t *next = context;
    for (size_t i = 0; i < size; ++i) {
        output[i] = (*next)++;
    }
    return RNC_OK;
}

static rnc_packet take_packet(rnc_link *sender) {
    rnc_link_event event;
    while (rnc_link_poll(sender, &event) == RNC_OK) {
        if (event.type == RNC_LINK_SEND) {
            /* Exercise the wire serialization as well as the link endpoints. */
            uint8_t wire[RNC_MAX_FRAME];
            size_t length;
            rnc_packet received;
            CHECK(rnc_packet_encode(&event.packet, wire, sizeof(wire), &length) == RNC_OK);
            CHECK(rnc_packet_decode(wire, length, &received) == RNC_OK);
            return received;
        }
    }
    fprintf(stderr, "Expected an outgoing Reticulum packet\n");
    exit(EXIT_FAILURE);
}

static void forward_packet(rnc_link *sender, rnc_link *receiver, uint64_t now) {
    rnc_packet received = take_packet(sender);
    CHECK(rnc_link_input(receiver, &received, now) == RNC_OK);
}

static void media_leg(rnc_link *sender, rnc_link *receiver,
                      rmobl_opus_profile profile, uint64_t now) {
    rmobl_opus_encoder *encoder = rmobl_opus_encoder_create(profile);
    rmobl_opus_decoder *decoder = rmobl_opus_decoder_create();
    int16_t pcm[RMOBL_OPUS_FRAME_SAMPLES];
    int16_t decoded[RMOBL_OPUS_FRAME_SAMPLES];
    uint8_t packet[RNC_LINK_MDU];
    int energy = 0;
    CHECK(encoder != NULL && decoder != NULL);

    for (size_t i = 0; i < RMOBL_OPUS_FRAME_SAMPLES; ++i) {
        pcm[i] = (int16_t)(((int)(i % 79u) - 39) * 300);
    }
    for (size_t i = 0; i < 4; ++i) {
        const int bytes = rmobl_opus_encode(encoder, pcm, RMOBL_OPUS_FRAME_SAMPLES,
                                           packet, sizeof(packet));
        CHECK(bytes > 0 && (size_t)bytes <= rnc_link_mdu(sender));
        /* Context 0 is used only to carry opaque test audio between these fixtures. */
        CHECK(rnc_link_send_packet(sender, 0, packet, (size_t)bytes, now) == RNC_OK);
        forward_packet(sender, receiver, now + 1);

        rnc_link_event event;
        do {
            CHECK(rnc_link_poll(receiver, &event) == RNC_OK);
        } while (event.type != RNC_LINK_PACKET);
        CHECK(event.size == (size_t)bytes && memcmp(event.data, packet, event.size) == 0);
        CHECK(rmobl_opus_decode(decoder, event.data, event.size, decoded,
                               RMOBL_OPUS_FRAME_SAMPLES) == RMOBL_OPUS_FRAME_SAMPLES);
        for (size_t sample = 0; sample < RMOBL_OPUS_FRAME_SAMPLES; ++sample) {
            energy += abs((int)decoded[sample]);
        }
        now += 20;
    }
    CHECK(energy > 100000);
    rmobl_opus_encoder_free(encoder);
    rmobl_opus_decoder_free(decoder);
}

int main(void) {
    uint8_t caller_random = 0;
    uint8_t answerer_random = 64;
    rnc_identity identity;
    rnc_packet publication;
    rnc_announce peer;
    CHECK(rnc_identity_generate(&identity, fixture_random, &answerer_random) == RNC_OK);
    CHECK(rnc_announce_create(&identity, "rmobl.test.audio", NULL, 0, 1700000000,
                              fixture_random, &answerer_random, &publication) == RNC_OK);
    CHECK(rnc_announce_verify(&publication, &peer) == RNC_OK);

    rnc_link *caller = rnc_link_new(fixture_random, &caller_random);
    rnc_link *answerer = rnc_link_new(fixture_random, &answerer_random);
    CHECK(caller != NULL && answerer != NULL);
    CHECK(rnc_link_open(caller, &peer, 100) == RNC_OK);
    rnc_packet request = take_packet(caller);
    CHECK(rnc_link_accept(answerer, &identity, peer.destination, &request, 101) == RNC_OK);
    forward_packet(answerer, caller, 102);
    forward_packet(caller, answerer, 103);
    CHECK(rnc_link_is_active(caller) && rnc_link_is_active(answerer));

    media_leg(caller, answerer, RMOBL_OPUS_WIDEBAND, 110);
    media_leg(answerer, caller, RMOBL_OPUS_NARROWBAND, 200);

    CHECK(rnc_link_close(caller, 300) == RNC_OK);
    forward_packet(caller, answerer, 301);
    CHECK(!rnc_link_is_active(caller) && !rnc_link_is_active(answerer));
    rnc_link_free(answerer);
    rnc_link_free(caller);
    rnc_identity_clear(&identity);
    return EXIT_SUCCESS;
}
