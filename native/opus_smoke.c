#include "opus_codec.h"

#include <opus.h>
#include <stdio.h>
#include <stdlib.h>

#define CHECK(expression) do { \
    if (!(expression)) { \
        fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #expression); \
        exit(EXIT_FAILURE); \
    } \
} while (0)

static void test_profile(rmobl_opus_profile profile, int bandwidth) {
    rmobl_opus_encoder *encoder = rmobl_opus_encoder_create(profile);
    rmobl_opus_decoder *decoder = rmobl_opus_decoder_create();
    int16_t input[RMOBL_OPUS_FRAME_SAMPLES];
    int16_t output[RMOBL_OPUS_MAX_DECODE_SAMPLES] = {0};
    uint8_t packet[256];
    CHECK(encoder != NULL && decoder != NULL);

    for (size_t i = 0; i < RMOBL_OPUS_FRAME_SAMPLES; ++i) {
        input[i] = (int16_t)(((int)(i % 79u) - 39) * 300);
    }

    CHECK(rmobl_opus_encode(encoder, input, RMOBL_OPUS_FRAME_SAMPLES - 1,
                           packet, sizeof(packet)) < 0);

    int energy = 0;
    for (int frame = 0; frame < 5; ++frame) {
        const int bytes = rmobl_opus_encode(encoder, input, RMOBL_OPUS_FRAME_SAMPLES,
                                           packet, sizeof(packet));
        CHECK(bytes > 0);
        CHECK(opus_packet_get_nb_channels(packet) == 1);
        CHECK(opus_packet_get_bandwidth(packet) == bandwidth);
        CHECK(opus_packet_get_nb_samples(packet, bytes, 16000) == 320);
        CHECK(rmobl_opus_decode(decoder, packet, (size_t)bytes, output,
                               RMOBL_OPUS_MAX_DECODE_SAMPLES) == 320);
        for (size_t i = 0; i < RMOBL_OPUS_FRAME_SAMPLES; ++i) {
            energy += abs((int)output[i]);
        }
    }
    CHECK(energy > 100000);
    const int bytes = rmobl_opus_encode(encoder, input, RMOBL_OPUS_FRAME_SAMPLES,
                                       packet, sizeof(packet));
    CHECK(bytes > 0);
    OpusRepacketizer *repacketizer = opus_repacketizer_create();
    CHECK(repacketizer != NULL);
    for (int frame = 0; frame < 6; ++frame) {
        CHECK(opus_repacketizer_cat(repacketizer, packet, bytes) == OPUS_OK);
    }
    uint8_t bundled[6 * sizeof(packet)];
    const int bundled_bytes = opus_repacketizer_out(repacketizer, bundled, sizeof(bundled));
    CHECK(bundled_bytes > 0);
    CHECK(rmobl_opus_decode(decoder, bundled, (size_t)bundled_bytes, output,
                           RMOBL_OPUS_MAX_DECODE_SAMPLES) == 1920);
    opus_repacketizer_destroy(repacketizer);
    CHECK(rmobl_opus_decode(decoder, NULL, 0, output, RMOBL_OPUS_MAX_DECODE_SAMPLES) == 320);
    CHECK(rmobl_opus_decode(decoder, packet, 0, output, RMOBL_OPUS_MAX_DECODE_SAMPLES) < 0);
    CHECK(rmobl_opus_decode(decoder, NULL, 0, output, RMOBL_OPUS_FRAME_SAMPLES - 1) < 0);
    rmobl_opus_decoder_free(decoder);
    rmobl_opus_encoder_free(encoder);
}

/* Radio bundles carry frames without lengths, so every frame is one size. */
static void test_constant_size(rmobl_opus_profile profile, int bytes) {
    rmobl_opus_encoder *encoder = rmobl_opus_encoder_create(profile);
    int16_t input[RMOBL_OPUS_FRAME_SAMPLES];
    uint8_t packet[256];
    CHECK(encoder != NULL);
    for (int frame = 0; frame < 50; ++frame) {
        for (size_t i = 0; i < RMOBL_OPUS_FRAME_SAMPLES; ++i) {
            /* quiet, loud and changing, so that a variable rate would show */
            input[i] = frame % 10 < 3 ? 0 : (int16_t)((int)((i * (frame + 3)) % 97u) * 250 - 12000);
        }
        CHECK(rmobl_opus_encode(encoder, input, RMOBL_OPUS_FRAME_SAMPLES, packet,
                                sizeof(packet)) == bytes);
        CHECK(opus_packet_get_bandwidth(packet) == OPUS_BANDWIDTH_NARROWBAND);
    }
    rmobl_opus_encoder_free(encoder);
}

int main(void) {
    test_constant_size(RMOBL_OPUS_RADIO_8K, 20);
    test_constant_size(RMOBL_OPUS_RADIO_6K, 15);
    CHECK(rmobl_opus_encoder_create((rmobl_opus_profile)-1) == NULL);
    test_profile(RMOBL_OPUS_WIDEBAND, OPUS_BANDWIDTH_WIDEBAND);
    test_profile(RMOBL_OPUS_NARROWBAND, OPUS_BANDWIDTH_NARROWBAND);
    return EXIT_SUCCESS;
}
