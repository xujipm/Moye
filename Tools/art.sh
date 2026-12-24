#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/Moye.iconset
resvg Tools/coast.svg Resources/coast.png
for n in 16 32 128 256 512; do
    resvg --width "$n" Tools/Icon.svg ".build/Moye.iconset/icon_${n}x${n}.png"
    resvg --width "$((n*2))" Tools/Icon.svg ".build/Moye.iconset/icon_${n}x${n}@2x.png"
done
iconutil -c icns .build/Moye.iconset -o Resources/Moye.icns
