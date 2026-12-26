#pragma once
#include <cstddef>
#include <cstdint>

// Beast firmware 0.01.029 sends a zero-length control notification on R1 recenter.
// Byte 1 is a rolling sequence number. Match the entire event header so that
// settings changes, acknowledgements, and IMU samples never trigger a reset.
inline bool isBeastRecenter(const uint8_t* bytes, size_t size) {
    return size == 64 && bytes[0] == 0x10 && bytes[2] == 0x30 &&
           bytes[3] == 0x71 && bytes[4] == 0 && bytes[5] == 0;
}
