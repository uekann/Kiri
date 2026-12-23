#!/bin/bash
# Only the release environment receives this key. Do not pass private material in command arguments.
set -euo pipefail
cd "$(dirname "$0")/.."
secret="${SPARKLE_PRIVATE_KEY:?The release environment must supply SPARKLE_PRIVATE_KEY}"
unset SPARKLE_PRIVATE_KEY
version="$(plutil -extract CFBundleShortVersionString raw Scripts/Info.plist)"
name="Kiri-$version-macOS-arm64.zip"
work="$(mktemp -d "$PWD/.build/sign.XXXXXXXX")"
mkdir "$work/feed"
cp ".build/releases/$name" "$work/feed/"
curl -fsSL --retry 3 --proto '=https' --proto-redir '=https' \
    https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-2.11.1.tar.xz -o "$work/sparkle.tar.xz"
echo "d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98  $work/sparkle.tar.xz" | shasum -a 256 -c -
tar -xf "$work/sparkle.tar.xz" -C "$work"
printf '%s' "$secret" | "$work/bin/generate_appcast" --ed-key-file - --maximum-deltas 0 \
    --download-url-prefix "https://github.com/uekann/Kiri/releases/download/v$version/" "$work/feed"
printf '%s' "$secret" | "$work/bin/sign_update" --ed-key-file - --verify "$work/feed/appcast.xml"
unset secret
swift Scripts/verify-update.swift "$work/feed"
cp "$work/feed/appcast.xml" .build/releases/appcast.xml
