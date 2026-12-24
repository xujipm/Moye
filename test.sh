#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
swiftc -target "$(uname -m)-apple-macosx26.0" -module-cache-path "$PWD/.build/modules" Sources/Core.swift Tests/CoreTests.swift -o .build/core-tests
.build/core-tests
node --test Tests/render.test.mjs
./build.sh test
for stage in write read; do
    MOYE_TEST_RUN=1 MOYE_LAYOUT_TEST="$stage" ./.build/tests/MoyeTest.app/Contents/MacOS/Moye
done
MOYE_TEST_RUN=1 ./.build/tests/MoyeTest.app/Contents/MacOS/Moye
