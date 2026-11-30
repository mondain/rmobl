#ifndef RMOBL_NODE_BRIDGE_H
#define RMOBL_NODE_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(__ANDROID__) || defined(__APPLE__)
#define RMOBL_NODE_API __attribute__((visibility("default")))
#else
#define RMOBL_NODE_API
#endif

#define RMOBL_DESTINATION_SIZE 16
#define RMOBL_PACKET_CAPACITY 500

/* One local identity per process, held only in memory. Calls require
 * serialized access. */

/* Generates a new identity and returns 1, or 0 on failure. */
RMOBL_NODE_API int rmobl_node_start(void);

/* Writes the local destination hash and returns 1, or 0 before start. */
RMOBL_NODE_API int rmobl_node_destination(uint8_t destination[RMOBL_DESTINATION_SIZE]);

/* Writes an announce for the local destination. Returns its size, or 0. */
RMOBL_NODE_API size_t rmobl_node_announce(uint32_t unix_seconds, uint8_t *packet,
                                          size_t capacity);

/* Returns 1 and writes the announced destination when the packet is an announce
 * with a valid signature. */
RMOBL_NODE_API int rmobl_node_read_announce(const uint8_t *packet, size_t size,
    uint8_t destination[RMOBL_DESTINATION_SIZE]);

#ifdef __cplusplus
}
#endif

#endif
