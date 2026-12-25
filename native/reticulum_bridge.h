#ifndef RMOBL_RETICULUM_BRIDGE_H
#define RMOBL_RETICULUM_BRIDGE_H

#ifdef __cplusplus
extern "C" {
#endif

/* Returns 1 if the linked Reticulum-C backend matches a known hash. */
#if defined(__ANDROID__) || defined(__APPLE__) || defined(__linux__)
__attribute__((visibility("default")))
#endif
int rmobl_reticulum_probe(void);

#ifdef __cplusplus
}
#endif

#endif
