#ifndef RMOBL_OPUS_CODEC_H
#define RMOBL_OPUS_CODEC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(__ANDROID__) || defined(__APPLE__) || defined(__linux__)
#define RMOBL_OPUS_API __attribute__((visibility("default")))
#else
#define RMOBL_OPUS_API
#endif

#define RMOBL_OPUS_SAMPLE_RATE 16000
#define RMOBL_OPUS_FRAME_SAMPLES 320
#define RMOBL_OPUS_MAX_DECODE_SAMPLES 1920

typedef enum rmobl_opus_profile {
    RMOBL_OPUS_WIDEBAND = 0,   /* 16 kb/s. */
    RMOBL_OPUS_NARROWBAND,     /* 12 kb/s. */
    /* Narrowband at a constant rate, so that every frame is one size. */
    RMOBL_OPUS_RADIO_8K,       /* 8 kb/s, 20 bytes a frame. */
    RMOBL_OPUS_RADIO_6K,       /* 6 kb/s, 15 bytes a frame. */
} rmobl_opus_profile;

typedef struct OpusEncoder rmobl_opus_encoder;
typedef struct OpusDecoder rmobl_opus_decoder;

/* Mono signed 16-bit PCM. Use one encoder and decoder per media direction.
 * Instances require serialized access. Creation returns NULL on failure. */
RMOBL_OPUS_API rmobl_opus_encoder *rmobl_opus_encoder_create(rmobl_opus_profile profile);
RMOBL_OPUS_API void rmobl_opus_encoder_free(rmobl_opus_encoder *encoder);
RMOBL_OPUS_API rmobl_opus_decoder *rmobl_opus_decoder_create(void);
RMOBL_OPUS_API void rmobl_opus_decoder_free(rmobl_opus_decoder *decoder);

/* Encodes exactly 20 ms. Returns raw Opus packet bytes written or a negative
 * libopus error code. Capacities are in bytes for packets and samples for PCM. */
RMOBL_OPUS_API int rmobl_opus_encode(rmobl_opus_encoder *encoder,
    const int16_t *pcm, size_t samples, uint8_t *packet, size_t packet_capacity);

/* Returns samples written or a negative libopus error code. A NULL packet
 * with size zero conceals one lost 20 ms frame. Output buffers may hold up to
 * 120 ms to accommodate packets containing multiple frames. */
RMOBL_OPUS_API int rmobl_opus_decode(rmobl_opus_decoder *decoder,
    const uint8_t *packet, size_t packet_size, int16_t *pcm, size_t pcm_capacity);

#ifdef __cplusplus
}
#endif

#endif
