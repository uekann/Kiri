#!/bin/bash
# Use a verified Homebrew bottle locally, without modifying the user's installation.
set -euo pipefail
cd "$(dirname "$0")/.."
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1
if [[ ! -x .build/audio/media-control/0.9.1/bin/media-control ]]; then
    command -v brew >/dev/null || exit 1
    brew fetch media-control
    mkdir -p .build/audio
    tar -xf "$(brew --cache media-control)" -C .build/audio
fi
test -x .build/audio/media-control/0.9.1/bin/media-control
