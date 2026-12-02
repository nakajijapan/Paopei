#!/bin/zsh
set -euo pipefail

ROOT_DIR="${0:A:h:h}"
cd "$ROOT_DIR"

app_path="$ROOT_DIR/dist/Paopei.app"
# Build a fresh bundle if Xcode would leave the previous executable inside it.
if [[ -f "$app_path/Contents/MacOS/NKJBlogPoster" ]]; then
  rm -rf "$app_path"
fi

xcodebuild \
  -project Paopei.xcodeproj \
  -scheme Paopei \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath "$ROOT_DIR/.build/xcode" \
  CONFIGURATION_BUILD_DIR="$ROOT_DIR/dist" \
  -quiet build

"$ROOT_DIR/scripts/version.sh" check-app "$app_path"
print "$app_path"
