#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build-stack
./TrackingLab/build.sh
swiftc -parse-as-library TrackingLab/StereoMask.swift -o .build-stack/StereoMask
swiftc DisplayCheck.swift -o .build-stack/DisplayCheck
sdk="${LUMEN_SDK:-SDK}"
clang++ -std=c++17 -I"$sdk/include" Bridge.cpp -L"$sdk/aarch64" -lglasses -framework IOKit -framework CoreFoundation -Wl,-rpath,"$HOME/Applications/Lumen.app/Contents/Frameworks" -o .build-stack/BeastBridge
