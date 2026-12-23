#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
config=${CONFIGURATION:-release}
spm=(--disable-keychain --scratch-path .build/xcode -c "$config" --arch arm64)
swift build "${spm[@]}"
bin="$(swift build "${spm[@]}" --show-bin-path)"
app="$PWD/Kiri.app"
staged="$(mktemp -d "$PWD/.build/package.XXXXXX")/Kiri.app"
mkdir -p "$staged/Contents/"{MacOS,Resources}
cp "$bin/Kiri" "$staged/Contents/MacOS/Kiri"
if [[ "$config" == release ]]; then
    xcrun strip -S "$staged/Contents/MacOS/Kiri"
fi
mkdir -p "$staged/Contents/Frameworks"
ditto "$bin/Sparkle.framework" "$staged/Contents/Frameworks/Sparkle.framework"
cp -R Licenses "$staged/Contents/Resources/"
cp Scripts/Info.plist "$staged/Contents/Info.plist"
cp LICENSE "$staged/Contents/Resources/"
cp -R Artwork/Wallpapers "$staged/Contents/Resources/"
if [[ "${KIRI_MEDIA:-1}" == 1 ]] && { [[ -n "${KIRI_MEDIA_DIR:-}" ]] || Scripts/prepare-media.sh; }; then
    source_dir="${KIRI_MEDIA_DIR:-.build/audio/media-control/0.9.1}"
    media="$staged/Contents/Resources/MediaControl"
    mkdir -p "$media"
    cp -R "$source_dir"/{bin,lib,Frameworks} "$media/"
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
