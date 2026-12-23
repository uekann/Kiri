#!/bin/bash
# Build a self-contained distribution without touching the installed or local Kiri.app.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export MACOSX_DEPLOYMENT_TARGET="$(plutil -extract LSMinimumSystemVersion raw Scripts/Info.plist)"
version="$(plutil -extract CFBundleShortVersionString raw Scripts/Info.plist)"
mkdir -p .build/releases
work="$(mktemp -d "$PWD/.build/release.XXXXXXXX")"
archive="$PWD/.build/releases/Kiri-$version-macOS-arm64.zip"

# A Homebrew bottle can be specific to the build host's OS and architecture.
src="$work/media-control"
git -c advice.detachedHead=false clone --quiet --depth 1 --branch v0.9.1 --no-tags \
    https://github.com/ungive/media-control.git "$src"
[[ "$(git -C "$src" rev-parse HEAD)" == b80ad0489268cdd9cc47b00410e133e5efcec49b ]]
git -C "$src" submodule update --init --depth 1 mediaremote-adapter
[[ "$(git -C "$src/mediaremote-adapter" rev-parse HEAD)" == ca788dc4375c50433e64c7891a8002eda2018a3d ]]
# Override both targets because the upstream subproject sets its own architecture list.
cat >> "$src/CMakeLists.txt" <<'CMAKE'

set_target_properties(MediaRemoteAdapter MediaRemoteAdapterTestClient PROPERTIES OSX_ARCHITECTURES arm64)
CMAKE
cmake -S "$src" -B "$work/cmake" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_INSTALL_PREFIX="$work/audio"
cmake --build "$work/cmake" --parallel 4
cmake --install "$work/cmake"
codesign --force --sign - --timestamp=none "$work/audio/lib/media-control/MediaRemoteAdapterTestClient"

mkdir "$work/Kiri"
cp -R Package.swift LICENSE Licenses Artwork Scripts Sources Tests "$work/Kiri/"
CONFIGURATION=release KIRI_MEDIA=1 KIRI_MEDIA_DIR="$work/audio" "$work/Kiri/Scripts/build.sh"

# Validate the actual bytes users will unpack, including framework symlinks.
name="$(basename "$archive")"
ditto -c -k --norsrc --noextattr --noacl --keepParent "$work/Kiri/Kiri.app" "$work/$name"
ditto -x -k "$work/$name" "$work/unpacked"
app="$work/unpacked/Kiri.app"
resources="$app/Contents/Resources"
media="$resources/MediaControl"
framework="$media/Frameworks/MediaRemoteAdapter.framework"
codesign --verify --strict --deep --all-architectures "$app"
codesign --verify --strict --all-architectures "$framework"
codesign --verify --strict --all-architectures "$media/lib/media-control/MediaRemoteAdapterTestClient"
for binary in "$app/Contents/MacOS/Kiri" "$media/lib/media-control/MediaRemoteAdapterTestClient" "$framework/MediaRemoteAdapter"; do
    [[ "$(xcrun lipo -archs "$binary")" == arm64 ]]
    xcrun vtool -show-build "$binary" | awk -v target="$MACOSX_DEPLOYMENT_TARGET" \
        '$1 == "minos" && $2 == target { matched++ } END { exit matched != 1 }'
    if LC_ALL=C grep -aFq '/Users/' "$binary"; then
        echo "個人のホームディレクトリのパスが含まれています。" >&2
        exit 1
    fi
done
[[ -x "$app/Contents/MacOS/Kiri" && -x "$media/bin/media-control" ]]
cmp LICENSE "$resources/LICENSE"
diff -r Licenses "$resources/Licenses"
diff -r Artwork/Wallpapers "$resources/Wallpapers"
mv "$work/$name" "$archive"
cd "$(dirname "$archive")"
shasum -a 256 "$name" | tee "$name.sha256"
