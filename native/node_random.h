#ifndef RMOBL_NODE_RANDOM_H
#define RMOBL_NODE_RANDOM_H

#include <reticulum_c/rnc.h>

/* System randomness for the bridges. Not part of the library's interface. */
rnc_result rmobl_random(void *context, uint8_t *output, size_t size);

#endif
