#!/bin/sh
# Builds and runs the decoder / diagnostics tests with synthetic data (no Joy-Con needed).
set -e
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 5 Sources/Decoder.swift Sources/MotionDiagnostics.swift Sources/DebugRecorder.swift \
  Sources/PointerEngine.swift Tests/PointerTests.swift Tests/main.swift -o build/joypointer-tests
./build/joypointer-tests
