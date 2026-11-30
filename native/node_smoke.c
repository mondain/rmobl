#include "node_bridge.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(expression) do { \
    if (!(expression)) { \
        fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #expression); \
        exit(EXIT_FAILURE); \
    } \
} while (0)

int main(void) {
    uint8_t own[RMOBL_DESTINATION_SIZE];
    uint8_t read[RMOBL_DESTINATION_SIZE];
    uint8_t packet[RMOBL_PACKET_CAPACITY];

    CHECK(rmobl_node_destination(own) == 0);
    CHECK(rmobl_node_announce(1700000000u, packet, sizeof(packet)) == 0);

    CHECK(rmobl_node_start() == 1);
    CHECK(rmobl_node_destination(own) == 1);
    const size_t size = rmobl_node_announce(1700000000u, packet, sizeof(packet));
    CHECK(size > 0 && size <= sizeof(packet));
    CHECK(rmobl_node_announce(1700000000u, packet, 8) == 0);

    CHECK(rmobl_node_read_announce(packet, size, read) == 1);
    CHECK(memcmp(own, read, sizeof(own)) == 0);

    packet[size - 1] ^= 1;
    CHECK(rmobl_node_read_announce(packet, size, read) == 0);
    CHECK(rmobl_node_read_announce(packet, 3, read) == 0);
    CHECK(rmobl_node_read_announce(NULL, 0, read) == 0);
    return EXIT_SUCCESS;
}
