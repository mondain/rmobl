#include "codec2_codec.h"

#include <stdlib.h>

#include "codec2.h"

struct rmobl_codec2 {
    struct CODEC2 *state;
    size_t samples;
    size_t bytes;
};

rmobl_codec2 *rmobl_codec2_create(int mode) {
    int id;
    switch (mode) {
    case 3200: id = CODEC2_MODE_3200; break;
    case 2400: id = CODEC2_MODE_2400; break;
    case 1600: id = CODEC2_MODE_1600; break;
    case 1200: id = CODEC2_MODE_1200; break;
    case 700: id = CODEC2_MODE_700C; break;
    default: return NULL;
    }
    rmobl_codec2 *codec = calloc(1, sizeof(*codec));
    if (codec == NULL) {
        return NULL;
    }
    codec->state = codec2_create(id);
    if (codec->state == NULL) {
        free(codec);
        return NULL;
    }
    codec->samples = (size_t)codec2_samples_per_frame(codec->state);
    codec->bytes = ((size_t)codec2_bits_per_frame(codec->state) + 7) / 8;
    return codec;
}

void rmobl_codec2_free(rmobl_codec2 *codec) {
    if (codec != NULL) {
        codec2_destroy(codec->state);
        free(codec);
    }
}

size_t rmobl_codec2_samples(const rmobl_codec2 *codec) {
    return codec != NULL ? codec->samples : 0;
}

size_t rmobl_codec2_bytes(const rmobl_codec2 *codec) {
    return codec != NULL ? codec->bytes : 0;
}

int rmobl_codec2_encode(rmobl_codec2 *codec, const int16_t *pcm, size_t samples,
                        uint8_t *out, size_t capacity) {
    if (codec == NULL || pcm == NULL || out == NULL || samples != codec->samples ||
        capacity < codec->bytes) {
        return -1;
    }
    /* codec2 does not change its input, though it is not declared so */
    codec2_encode(codec->state, out, (short *)pcm);
    return (int)codec->bytes;
}

int rmobl_codec2_decode(rmobl_codec2 *codec, const uint8_t *in, size_t size,
                        int16_t *pcm, size_t capacity) {
    if (codec == NULL || in == NULL || pcm == NULL || size != codec->bytes ||
        capacity < codec->samples) {
        return -1;
    }
    codec2_decode(codec->state, pcm, in);
    return (int)codec->samples;
}
