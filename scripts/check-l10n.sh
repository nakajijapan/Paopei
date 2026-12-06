#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"

resources="Sources/Paopei/Resources"
plutil -lint "$resources"/{en,ja}.lproj/Localizable.strings

version=0.9.12
checksum=f9517654bc2c50a94a88742c0792358c94ea60a5d01f08b0f927642d2cdb0e2d
tool_dir="$PWD/.build/tools/locheck-$version"
if [[ ! -x "$tool_dir/locheck" ]]; then
  mkdir -p "$tool_dir"
  (
    download_dir=$(mktemp -d "$tool_dir/download.XXXXXX")
    trap 'rm -rf "$download_dir"' EXIT
    cd "$download_dir"
    curl -fsSL --retry 3 "https://github.com/Asana/locheck/releases/download/$version/locheck.zip" -o locheck.zip
    printf '%s  locheck.zip\n' "$checksum" | shasum -a 256 --check
    unzip -q locheck.zip locheck
    mv locheck "$tool_dir/locheck"
  )
fi

exec "$tool_dir/locheck" discoverlproj "$resources" --base en --treat-warnings-as-errors
