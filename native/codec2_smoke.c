#include "codec2_codec.h"

#include <stdio.h>
#include <stdlib.h>

#define CHECK(expression) do { \
    if (!(expression)) { \
        fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #expression); \
        exit(EXIT_FAILURE); \
    } \
} while (0)

static void test_mode(int mode, size_t samples, size_t bytes) {
    rmobl_codec2 *codec = rmobl_codec2_create(mode);
    rmobl_codec2 *far = rmobl_codec2_create(mode);
    int16_t input[320];
    int16_t output[320] = {0};
    uint8_t packet[16];
    long long energy = 0;
    CHECK(codec != NULL && far != NULL);
    CHECK(rmobl_codec2_samples(codec) == samples);
    CHECK(rmobl_codec2_bytes(codec) == bytes);
    for (int frame = 0; frame < 20; ++frame) {
        for (size_t i = 0; i < samples; ++i) {
            input[i] = (int16_t)((int)((i + frame * samples) % 53u) * 400 - 10400);
        }
        CHECK(rmobl_codec2_encode(codec, input, samples, packet, sizeof(packet)) == (int)bytes);
        CHECK(rmobl_codec2_decode(far, packet, bytes, output, 320) == (int)samples);
        for (size_t i = 0; i < samples; ++i) {
            energy += llabs((long long)output[i]);
        }
    }
    CHECK(energy > 100000);
    CHECK(rmobl_codec2_encode(codec, input, samples - 1, packet, sizeof(packet)) < 0);
    CHECK(rmobl_codec2_encode(codec, input, samples, packet, bytes - 1) < 0);
    CHECK(rmobl_codec2_decode(far, packet, bytes - 1, output, 320) < 0);
    CHECK(rmobl_codec2_decode(far, packet, bytes, output, samples - 1) < 0);
    rmobl_codec2_free(codec);
    rmobl_codec2_free(far);
}

int main(void) {
    CHECK(rmobl_codec2_create(1000) == NULL);
    test_mode(3200, 160, 8);
    test_mode(2400, 160, 6);
    test_mode(1600, 320, 8);
    test_mode(1200, 320, 6);
    test_mode(700, 320, 4);
    rmobl_codec2_free(NULL);
    return EXIT_SUCCESS;
}
