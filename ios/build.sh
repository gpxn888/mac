#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d)
app="$out/Payload/PalmDesk.app"
mkdir -p "$app"
xcrun --sdk iphoneos swiftc -swift-version 5 -parse-as-library -O -target arm64-apple-ios16.0 -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" *.swift -o "$app/PalmDesk"
cp Info.plist "$app/"
swift tools/Icon.swift "$app"
codesign -s - --timestamp=none "$app"
codesign --verify --strict "$app"
(cd "$out" && zip -qr PalmDesk.ipa Payload)
mv "$out/PalmDesk.ipa" .
