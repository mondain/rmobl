#include "reticulum_bridge.h"

int main(void) {
    return rmobl_reticulum_probe() == 1 ? 0 : 1;
}
