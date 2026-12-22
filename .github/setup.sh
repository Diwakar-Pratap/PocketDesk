#!/bin/bash
# Creates the Xcode project. Uses XcodeGen's own ready-made release, because Homebrew compiles it from source on Intel Macs.
set -eo pipefail
dir=$(mktemp -d)
curl -fsSL --retry 3 -o "$dir/xcodegen.zip" https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
unzip -q "$dir/xcodegen.zip" -d "$dir"
"$dir/xcodegen/bin/xcodegen"
