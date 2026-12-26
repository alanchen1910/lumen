#include "Recenter.h"
#include <cassert>
int main() {
    uint8_t report[64] = {0x10, 0x3a, 0x30, 0x71, 0, 0};
    assert(isBeastRecenter(report, sizeof(report)));
    assert(!isBeastRecenter(report, 4));
    report[1] = 0x3b;
    assert(isBeastRecenter(report, sizeof(report)));
    report[2] = 0x22;
    report[4] = 1;
    assert(!isBeastRecenter(report, sizeof(report)));
    report[2] = 0x30;
    report[3] = 0x73;
    assert(!isBeastRecenter(report, sizeof(report)));
}
