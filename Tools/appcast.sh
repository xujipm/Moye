#!/bin/bash
# Generate a signed, single-release feed without publishing or exporting any key.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    ""|--test|--prepare) ;;
    *) echo 'Usage: ./Tools/appcast.sh [--test|--prepare]' >&2; exit 64 ;;
esac
mkdir -p .build
tools="$PWD/.build/sparkle-tools-2.11.1"
scratch=$(mktemp -d "$PWD/.build/appcast.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
archive="$tools/Sparkle-2.11.1.tar.xz"
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
build=$(plutil -extract CFBundleVersion raw Resources/Info.plist)
zip="Moye-$version-macOS-universal.zip"
mkdir -p "$tools"
if [[ ! -f "$archive" ]]; then
    curl -q -fLsS --proto '=https' --proto-redir '=https' --retry 2 \
        "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-2.11.1.tar.xz" \
        -o "$scratch/sparkle.tar.xz"
    mv "$scratch/sparkle.tar.xz" "$archive"
fi
echo "d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98  $archive" | shasum -a 256 -c -
tar -xJf "$archive" -C "$tools" bin
if [[ "${1:-}" == "--prepare" ]]; then exit 0; fi
(cd dist && shasum -a 256 -c "$zip.sha256")
app="$scratch/verify/墨页.app"
ditto -x -k "dist/$zip" "$scratch/verify"
codesign --verify --deep --strict "$app"
for field in CFBundleIdentifier CFBundleVersion CFBundleShortVersionString SUPublicEDKey SUFeedURL SURequireSignedFeed SURequireFeedBundleIdentifier SUVerifyUpdateBeforeExtraction; do
    if [[ "$(plutil -extract "$field" raw "$app/Contents/Info.plist")" != "$(plutil -extract "$field" raw Resources/Info.plist)" ]]; then
        echo "Archive does not match this project's $field. Run ./build.sh release first." >&2
        exit 1
    fi
done
if [[ "${1:-}" == "--test" ]]; then
    node Tests/updates.mjs "$app"
    exit 0
fi
key=me.xuji.moye.updates
expected=$(plutil -extract SUPublicEDKey raw Resources/Info.plist)
[[ "$("$tools/bin/generate_keys" --account "$key" -p)" == "$expected" ]] || {
    echo "No matching Sparkle signing identity for this build." >&2
    exit 1
}
dest="$scratch/publish"
mkdir "$dest"
cp "dist/$zip" "$dest/"
if [[ -f "Docs/releases/$version.txt" ]]; then
    cp "Docs/releases/$version.txt" "$dest/${zip%.zip}.txt"
fi
prefix="https://github.com/xujipm/Moye/releases/download/v$version/"
"$tools/bin/generate_appcast" --account "$key" --download-url-prefix "$prefix" \
    --embed-release-notes "$dest"
feed="$dest/appcast.xml"
"$tools/bin/sign_update" --account "$key" --verify "$feed"
signature=$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$feed")
[[ -n "$signature" && "$(xmllint --xpath 'string(//enclosure/@url)' "$feed")" == "$prefix$zip" ]]
[[ "$(xmllint --xpath 'string(//*[local-name()="version"])' "$feed")" == "$build" ]]
[[ "$(xmllint --xpath 'string(//*[local-name()="shortVersionString"])' "$feed")" == "$version" ]]
[[ "$(xmllint --xpath 'string(//*[local-name()="bundleIdentifier"])' "$feed")" == "$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)" ]]
"$tools/bin/sign_update" --account "$key" --verify "$dest/$zip" "$signature"
cmp "$dest/$zip" "dist/$zip"
mv "$feed" dist/appcast.xml
echo "Signed and verified dist/appcast.xml for $zip"
