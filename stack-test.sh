#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .build-stack
clang++ -std=c++17 RecenterTests.cpp -o .build-stack/test-recenter
.build-stack/test-recenter
clang -fobjc-arc -c Virtual.m -o .build-stack/Virtual.o
swiftc -parse-as-library -import-objc-header Virtual.h Pointer.swift Renderer.swift StackTests.swift .build-stack/Virtual.o -o .build-stack/test-display
.build-stack/test-display "$@"
