#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
sources=(Sources/*.swift)
xcrun swiftc -target "$(uname -m)-apple-macosx14.0" -Xlinker -weak_framework -Xlinker Translation \
    "${(@)sources:#Sources/main.swift}" Tests/main.swift -o "$temp/WeChatShotChecks"
"$temp/WeChatShotChecks" "$@"
