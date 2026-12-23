#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
config=${CONFIGURATION:-release}
spm=(--scratch-path .build/xcode -c "$config")
swift build "${spm[@]}"
bin="$(swift build "${spm[@]}" --show-bin-path)"
app="$PWD/Kiri.app"
staged="$(mktemp -d "$PWD/.build/package.XXXXXX")/Kiri.app"
mkdir -p "$staged/Contents/"{MacOS,Resources}
cp "$bin/Kiri" "$staged/Contents/MacOS/Kiri"
cp Scripts/Info.plist "$staged/Contents/Info.plist"
cp -R Artwork/Wallpapers "$staged/Contents/Resources/"
if [[ "${KIRI_MEDIA:-1}" == 1 ]] && Scripts/prepare-media.sh; then
    media="$staged/Contents/Resources/MediaControl"
    mkdir -p "$media"
    cp -R .build/audio/media-control/0.9.1/{bin,lib,Frameworks} "$media/"
    cp -R Licenses "$staged/Contents/Resources/"
else
    echo "media-control を省略しました。音楽は Spotify と Apple Music に対応します。" >&2
fi
swift Scripts/Icon.swift .build/Kiri.iconset
iconutil --convert icns -o "$staged/Contents/Resources/Kiri.icns" .build/Kiri.iconset
plutil -lint "$staged/Contents/Info.plist"
codesign --force --sign "${KIRI_SIGN_IDENTITY:--}" --timestamp=none "$staged"
codesign --verify --deep --strict "$staged"
if [[ -e "$app" ]]; then
    [[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == "local.kiri.desktop" ]]
    mv "$app" "$(dirname "$staged")/previous.app"
fi
mv "$staged" "$app"
echo "$app"
