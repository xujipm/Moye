#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
minimum=$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)
swiftc -target "$(uname -m)-apple-macosx$minimum" -module-cache-path "$PWD/.build/modules" Sources/Core.swift Tests/CoreTests.swift -o .build/core-tests
.build/core-tests
node --test Tests/render.test.mjs
./build.sh test
# Keep preferences across paired launches while preventing AppKit from
# opening windows belonging to a previous, unrelated set of fixtures.
app=(./.build/tests/MoyeTest.app/Contents/MacOS/Moye -ApplePersistenceIgnoreState YES -NSQuitAlwaysKeepsWindows NO)
for stage in write read; do
    MOYE_TEST_RUN=1 MOYE_LAYOUT_TEST="$stage" "${app[@]}"
done
for stage in write read; do
    MOYE_TEST_RUN=1 MOYE_HISTORY_TEST="$stage" "${app[@]}"
done
MOYE_TEST_RUN=1 "${app[@]}"
