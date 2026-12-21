#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d)
app="$out/Payload/PalmDesk.app"
mkdir -p "$app"
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
arch=arm64-apple-ios16.2
(cd ../peer
 export CC="$(xcrun --sdk iphoneos -f clang)" CGO_ENABLED=1 GOOS=ios GOARCH=arm64
 export CGO_CFLAGS="-isysroot $sdk -target $arch" CGO_LDFLAGS="-isysroot $sdk -target $arch"
 go build -tags palmios -trimpath -buildmode=c-archive -o "$out/palmrtc.a" .)
bash ../peer/notices.sh ios > "$app/NOTICES.txt"
cat ThirdParty/Guacamole/NOTICE ThirdParty/Guacamole/LICENSE >> "$app/NOTICES.txt"
swift=(xcrun --sdk iphoneos swiftc -swift-version 5 -parse-as-library -O -target "$arch" -sdk "$sdk")
ext="$app/PlugIns/PalmIsland.appex"
mkdir -p "$ext"
# Use the system extension entry while retaining the Swift WidgetKit main symbol.
"${swift[@]}" -application-extension -Xlinker -e -Xlinker _NSExtensionMain -Xlinker -u -Xlinker _main Island/Island.swift Attributes.swift -o "$ext/PalmIsland"
nm "$ext/PalmIsland" > "$out/island-symbols"
grep -q ' U _NSExtensionMain$' "$out/island-symbols"
grep -q ' T _main$' "$out/island-symbols"
cp Island/Info.plist "$ext/"
codesign -s - --timestamp=none "$ext"
"${swift[@]}" -import-objc-header "$out/palmrtc.h" *.swift "$out/palmrtc.a" -framework SystemConfiguration -framework Security -o "$app/PalmDesk"
cp Info.plist "$app/"
swift tools/Icon.swift "$app"
codesign -s - --timestamp=none "$app"
codesign --verify --strict "$app"
(cd "$out" && zip -qr PalmDesk.ipa Payload)
mv "$out/PalmDesk.ipa" .
