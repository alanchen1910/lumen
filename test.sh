#!/bin/bash
set -eu
cd "$(dirname "$0")"
testdir=$(mktemp -d)
swiftc -parse-as-library -DTESTING -module-cache-path "${TMPDIR:-/tmp}/LumenCache" Lumen.swift CheckTests.swift -o "$testdir/check"
"$testdir/check"
clang -fobjc-arc -c Virtual.m -o "$testdir/Virtual.o"
prefs="$testdir/LumenPreferences-$(uuidgen)"
swiftc -parse-as-library -DPREFERENCE_TEST -module-cache-path "${TMPDIR:-/tmp}/LumenCache" -import-objc-header Virtual.h Lumen.swift Stack.swift Login.swift LeanCamera.swift TrackingLab/Lean.swift Pointer.swift Renderer.swift PreferenceTests.swift "$testdir/Virtual.o" -o "$prefs"
"$prefs"
