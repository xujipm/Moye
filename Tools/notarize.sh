#!/bin/bash
# Local preflight by default. Only --submit sends a signed archive to Apple.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:---check}" in --check|--submit) ;; *) echo "Usage: $0 [--check|--submit]" >&2; exit 64 ;; esac
xcrun --find notarytool >/dev/null
xcrun --find stapler >/dev/null
if [[ "${MOYE_SIGN_IDENTITY:-}" != "Developer ID Application: "* || -z "${MOYE_NOTARY_PROFILE:-}" ]]; then
    echo 'Set MOYE_SIGN_IDENTITY and MOYE_NOTARY_PROFILE to the Developer ID identity and keychain profile names.' >&2
    exit 78
fi
if ! security find-identity -v -p codesigning | grep -Fq -- "\"$MOYE_SIGN_IDENTITY\""; then
    echo "No matching Developer ID Application identity and private key." >&2
    exit 78
fi
if [[ "${1:---check}" == --check ]]; then
    echo "Local signing identity and tools available. Profile will be verified only during submission."
    exit 0
fi
./build.sh release
app=".build/release/墨页.app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
zip="Moye-$version-macOS-universal.zip"
codesign --verify --strict --deep "$app"
codesign --display --verbose=4 "$app" 2>&1 | grep -Fqx "Authority=$MOYE_SIGN_IDENTITY"
(cd dist && shasum -a 256 -c "$zip.sha256")
tmp=$(mktemp -d "$PWD/.build/notary.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
xcrun notarytool submit "dist/$zip" --keychain-profile "$MOYE_NOTARY_PROFILE" --wait --output-format json >"$tmp/result.json"
status=$(plutil -extract status raw "$tmp/result.json")
if [[ "$status" != Accepted ]]; then
    echo "Notarization status $status, submission $(plutil -extract id raw "$tmp/result.json")." >&2
    exit 1
fi
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
ditto -c -k --norsrc --keepParent "$app" "$tmp/$zip"
ditto -x -k "$tmp/$zip" "$tmp/check"
codesign --verify --strict --deep "$tmp/check/墨页.app"
xcrun stapler validate "$tmp/check/墨页.app"
mv "$tmp/$zip" "dist/$zip"
(cd dist && shasum -a 256 "$zip" | tee "$zip.sha256")
echo "Notarized archive ready. Regenerate and verify the Sparkle feed before publishing."
