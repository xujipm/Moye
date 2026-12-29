#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build dist
name="墨页"
extra=()
options=(-O -whole-module-optimization)
if [[ "${1:-}" == "test" ]]; then
    name=MoyeTest
    extra=(-D INTEGRATION Tests/Integration.swift Tests/WindowProof.swift Tests/LayoutTests.swift Tests/LiveTests.swift Tests/UpgradeTests.swift Tests/IterationTests.swift Tests/AppearanceTests.swift Tests/InkTests.swift Tests/SceneTests.swift Tests/DirectoryTests.swift Tests/ExportTests.swift Tests/ChapterStripTests.swift)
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
mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources" "$stage/Contents/Frameworks"
frameworks="$stage/Contents/Frameworks"
echo 'c5ce0369fc2ae6cd6ed1ef52ab5ed28aa7cd07656c759b9d9935a69aff2a000f  Vendor/Sparkle-2.11.1.framework.tar.xz' | shasum -a 256 -c -
tar -xJf Vendor/Sparkle-2.11.1.framework.tar.xz -C "$frameworks"
codesign --verify --deep --strict "$frameworks/Sparkle.framework"
minimum=$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)
architectures=("$(uname -m)")
if [[ "${1:-}" == "release" ]]; then architectures=(arm64 x86_64); fi
slices=()
for arch in "${architectures[@]}"; do
    swiftc -module-name Moye -target "$arch-apple-macosx$minimum" -module-cache-path "$PWD/.build/modules" \
        -F "$frameworks" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
        "${options[@]}" Sources/*.swift ${extra[@]+"${extra[@]}"} -o "$scratch/Moye-$arch"
    slices+=("$scratch/Moye-$arch")
done
binary="$stage/Contents/MacOS/Moye"
lipo -create "${slices[@]}" -output "$binary"
lipo "$binary" -verify_arch "${architectures[@]}"
cp Resources/Info.plist "$stage/Contents/Info.plist"
if [[ "$name" == MoyeTest ]]; then
    plutil -replace CFBundleIdentifier -string me.xuji.moye.test "$stage/Contents/Info.plist"
    plutil -insert LSBackgroundOnly -bool true "$stage/Contents/Info.plist"
fi
plutil -lint "$stage/Contents/Info.plist"
cp Resources/{ReadingWidth.js,Preview.js,Preview.css,海边手记.md,潮汐札记.md,湖上小记.md,coast.png,Moye.icns} \
    Resources/{Celadon,Plum,Bamboo,PineLake}.png Vendor/{render.min.js,第三方许可.txt} "$stage/Contents/Resources/"
if [[ "${1:-}" == "release" && -n "${MOYE_SIGN_IDENTITY:-}" ]]; then
    [[ "$MOYE_SIGN_IDENTITY" == "Developer ID Application: "* ]] || { echo "Expected a Developer ID Application identity" >&2; exit 1; }
    sign=(codesign --force --sign "$MOYE_SIGN_IDENTITY" --options runtime --timestamp)
    sparkle="$frameworks/Sparkle.framework"
    nested="$sparkle/Versions/B"
    # Sign nested executables before their containers, as specified by Sparkle.
    "${sign[@]}" "$nested/XPCServices/Installer.xpc"
    "${sign[@]}" --preserve-metadata=entitlements "$nested/XPCServices/Downloader.xpc"
    "${sign[@]}" "$nested/Autoupdate"
    "${sign[@]}" "$nested/Updater.app"
    "${sign[@]}" "$sparkle"
    "${sign[@]}" "$stage"
    codesign --verify --deep --strict "$stage"
    codesign --display --verbose=4 "$stage" 2>&1 | grep -Fqx "Authority=$MOYE_SIGN_IDENTITY"
else
    codesign --force --sign - "$stage"
fi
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
    archive="Moye-$version-macOS-universal.zip"
    ditto -c -k --norsrc --keepParent "$bundle" "$scratch/$archive"
    ditto -x -k "$scratch/$archive" "$scratch/check"
    # Compare the framework's symlinks themselves, not their targets repeatedly.
    diff --no-dereference -qr "$bundle" "$scratch/check/$name.app"
    codesign --verify --deep --strict "$scratch/check/$name.app"
    if [[ -f dist/appcast.xml ]]; then
        mv dist/appcast.xml "$PWD/.build/previous-appcast-$(date +%s)-$$.xml"
    fi
    mv "$scratch/$archive" dist/
    (cd dist && shasum -a 256 "$archive" | tee "$archive.sha256")
fi
