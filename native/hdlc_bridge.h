#ifndef RMOBL_HDLC_BRIDGE_H
#define RMOBL_HDLC_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(__ANDROID__) || defined(__APPLE__) || defined(__linux__)
#define RMOBL_HDLC_API __attribute__((visibility("default")))
#else
#define RMOBL_HDLC_API
#endif

/* The largest packet Reticulum-C frames, and the size of its encoding. */
#define RMOBL_HDLC_PACKET_CAPACITY 4160
#define RMOBL_HDLC_ENCODED_CAPACITY (2 * RMOBL_HDLC_PACKET_CAPACITY + 2)

/* HDLC framing as used on Reticulum stream interfaces. Use one decoder per
 * connection, with serialized access. Creation returns NULL on failure. */
typedef struct rmobl_hdlc rmobl_hdlc;

RMOBL_HDLC_API rmobl_hdlc *rmobl_hdlc_decoder_create(void);
RMOBL_HDLC_API void rmobl_hdlc_decoder_free(rmobl_hdlc *decoder);

/* Frames one packet. Returns the bytes written, or 0. */
RMOBL_HDLC_API size_t rmobl_hdlc_frame(const uint8_t *packet, size_t size,
    uint8_t *output, size_t capacity);

/* Reads stream bytes until one packet is complete or the input ends. Sets
 * consumed and returns the packet size, or 0 when more input is needed. Call
 * again with the remaining input. Invalid and overlong frames are dropped.
 * The capacity must be at least RMOBL_HDLC_PACKET_CAPACITY. */
RMOBL_HDLC_API size_t rmobl_hdlc_read(rmobl_hdlc *decoder, const uint8_t *input,
    size_t size, size_t *consumed, uint8_t *packet, size_t capacity);

#ifdef __cplusplus
}
#endif

#endif
