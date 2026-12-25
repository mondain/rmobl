#ifndef RMOBL_NODE_BRIDGE_H
#define RMOBL_NODE_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(__ANDROID__) || defined(__APPLE__) || defined(__linux__)
#define RMOBL_NODE_API __attribute__((visibility("default")))
#else
#define RMOBL_NODE_API
#endif

#define RMOBL_DESTINATION_SIZE 16
#define RMOBL_PACKET_CAPACITY 500

/* Network stamps (RNS 1.6): proof of work that nodes require of what they pass
 * on. An announce's stamp depends only on the identity, so it is searched once
 * and kept. It is searched at the cost the reference stamps its own with. */
#define RMOBL_STAMP_MATERIAL_SIZE 90
#define RMOBL_STAMP_SIZE 14
#define RMOBL_STAMP_COST 25.0

/* Searches for a stamp that meets cost over material, trying at most
 * max_attempts times (0 means 2^32). Returns 1 and writes stamp when found.
 * It blocks for seconds, and may run on any thread. */
RMOBL_NODE_API int rmobl_stamp_find(const uint8_t material[RMOBL_STAMP_MATERIAL_SIZE],
    double cost, uint32_t max_attempts, uint8_t stamp[RMOBL_STAMP_SIZE]);

/* One local identity per process, held only in memory. Calls require
 * serialized access. */

/* Generates a new identity and returns 1, or 0 on failure. */
RMOBL_NODE_API int rmobl_node_start(void);

/* Writes the local destination hash and returns 1, or 0 before start. */
RMOBL_NODE_API int rmobl_node_destination(uint8_t destination[RMOBL_DESTINATION_SIZE]);

/* Writes what a stamp for the local destination covers. Returns 0 before start. */
RMOBL_NODE_API int rmobl_node_stamp_material(uint8_t material[RMOBL_STAMP_MATERIAL_SIZE]);

/* Announces carry stamp from now on. Returns 0 when it is not the local
 * destination's or falls short of RMOBL_STAMP_COST. */
RMOBL_NODE_API int rmobl_node_set_stamp(const uint8_t stamp[RMOBL_STAMP_SIZE]);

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
