#ifndef RMOBL_CODEC2_CODEC_H
#define RMOBL_CODEC2_CODEC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(__ANDROID__) || defined(__APPLE__) || defined(__linux__)
#define RMOBL_CODEC2_API __attribute__((visibility("default")))
#else
#define RMOBL_CODEC2_API
#endif

/* Codec2, for radio settings too slow for Opus. Mono signed 16-bit PCM at
 * 8000 Hz. Modes are their bit rates: 3200, 2400, 1600, 1200 and 700 (700C).
 * One instance per media direction; instances require serialized access. */
typedef struct rmobl_codec2 rmobl_codec2;

/* NULL for an unknown mode or without memory. */
RMOBL_CODEC2_API rmobl_codec2 *rmobl_codec2_create(int mode);
RMOBL_CODEC2_API void rmobl_codec2_free(rmobl_codec2 *codec);

/* The samples and bytes of one frame. */
RMOBL_CODEC2_API size_t rmobl_codec2_samples(const rmobl_codec2 *codec);
RMOBL_CODEC2_API size_t rmobl_codec2_bytes(const rmobl_codec2 *codec);

/* Encodes exactly one frame. Returns the bytes written, or -1. */
RMOBL_CODEC2_API int rmobl_codec2_encode(rmobl_codec2 *codec, const int16_t *pcm,
    size_t samples, uint8_t *out, size_t capacity);

/* Decodes exactly one frame. Returns the samples written, or -1. capacity is
 * in samples. */
RMOBL_CODEC2_API int rmobl_codec2_decode(rmobl_codec2 *codec, const uint8_t *in,
    size_t size, int16_t *pcm, size_t capacity);

#ifdef __cplusplus
}
#endif

#endif
