#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build dist
name="墨页"
extra=()
options=(-O -whole-module-optimization)
if [[ "${1:-}" == "test" ]]; then
    name=MoyeTest
    extra=(-D INTEGRATION Tests/Integration.swift Tests/WindowProof.swift Tests/LayoutTests.swift Tests/LiveTests.swift)
    options=(-Onone)
elif [[ "${1:-}" == "debug" ]]; then
    options=(-Onone)
fi
bundle="$PWD/dist/$name.app"
if [[ "$name" == MoyeTest ]]; then
    mkdir -p .build/tests
    bundle="$PWD/.build/tests/$name.app"
elif [[ "${1:-}" == "release" ]]; then
    mkdir -p .build/release
    bundle="$PWD/.build/release/$name.app"
fi
scratch=$(mktemp -d "$PWD/.build/stage.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
stage="$scratch/$name.app"
mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources"
swiftc -module-name Moye -target "$(uname -m)-apple-macosx26.0" -module-cache-path "$PWD/.build/modules" "${options[@]}" Sources/*.swift ${extra[@]+"${extra[@]}"} -o "$stage/Contents/MacOS/Moye"
cp Resources/Info.plist "$stage/Contents/Info.plist"
if [[ "$name" == MoyeTest ]]; then
    plutil -replace CFBundleIdentifier -string me.xuji.moye.test "$stage/Contents/Info.plist"
fi
plutil -lint "$stage/Contents/Info.plist"
cp Resources/{ReadingWidth.js,Preview.js,Preview.css,海边手记.md,coast.png,Moye.icns} Vendor/{render.min.js,第三方许可.txt} "$stage/Contents/Resources/"
codesign --force --sign - "$stage"
codesign --verify --strict --verbose=2 "$stage"
if [[ -e "$bundle" ]]; then
    if [[ "$(plutil -extract CFBundleIdentifier raw "$bundle/Contents/Info.plist")" != "$(plutil -extract CFBundleIdentifier raw "$stage/Contents/Info.plist")" ]]; then
        echo "Unexpected app at destination" >&2
        exit 1
    fi
    mv "$bundle" "$PWD/.build/previous-$name-$(date +%s)-$$.old"
fi
mv "$stage" "$bundle"
echo "$bundle"
if [[ "${1:-}" == "release" ]]; then
    version=$(plutil -extract CFBundleShortVersionString raw "$bundle/Contents/Info.plist")
    archive="Moye-$version-macOS-$(uname -m).zip"
    ditto -c -k --norsrc --keepParent "$bundle" "$scratch/$archive"
    ditto -x -k "$scratch/$archive" "$scratch/check"
    diff -qr "$bundle" "$scratch/check/$name.app"
    codesign --verify --deep --strict "$scratch/check/$name.app"
    mv "$scratch/$archive" dist/
    (cd dist && shasum -a 256 "$archive" | tee "$archive.sha256")
fi
