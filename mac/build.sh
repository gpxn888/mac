#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:?provide a new .app path}"
[[ $# == 1 || ( $# == 2 && ( "$2" == --test-only || "$2" == --interactive ) ) ]]
[[ "$out" == *.app && ! -e "$out" ]]
destination="$out"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
out="$stage/掌桌.app"
base="$out/Contents"
res="$base/Resources"
mkdir -p "$base/MacOS" "$res/host"
cat > "$base/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>PalmDesk</string>
<key>CFBundleName</key><string>掌桌</string>
<key>CFBundleDisplayName</key><string>掌桌</string>
<key>CFBundleIdentifier</key><string>local.palmdesk.host</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>Palm.icns</string>
<key>CFBundleVersion</key><string>53</string>
<key>CFBundleShortVersionString</key><string>0.45</string>
<key>LSUIElement</key><true/>
<key>NSDownloadsFolderUsageDescription</key><string>在下载目录的「掌桌接收」中保存和取回已配对手机的文件。</string>
<key>NSLocalNetworkUsageDescription</key><string>让已配对的 iPhone 连接本机。</string>
</dict></plist>
PLIST
if [[ ${2:-} == --interactive ]]; then
    [[ "$(basename "$destination")" == 掌桌低延迟.app ]]
    plutil -replace CFBundleIdentifier -string local.palmdesk.interactive "$base/Info.plist"
    plutil -replace CFBundleName -string 掌桌低延迟 "$base/Info.plist"
    plutil -replace CFBundleDisplayName -string 掌桌低延迟 "$base/Info.plist"
fi
swiftc -parse-as-library mac/Host.swift -o "$base/MacOS/PalmDesk"
icons="$(mktemp -d)/Palm.iconset"
mkdir "$icons"
for n in 16 32 128 256 512;do
    sips -z "$n" "$n" docs/icon.png --out "$icons/icon_${n}x${n}.png" >/dev/null
    sips -z "$((n*2))" "$((n*2))" docs/icon.png --out "$icons/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil --convert icns "$icons" -o "$res/Palm.icns"
cp mac/hostctl.py login_service.py server.py cable.py connection_health.py ios_pair.py ios_push.py lan_listener.py live_host.py native_view.py peer_link.py popup_alerts.py relay.py stun_binding.py transfers.py web_push.py watch_hook.py PairQR.swift phone.html viewer.css viewer.js "$res/host/"
swiftc Bridge.swift -o "$res/host/bridge"
swiftc Stream.swift -o "$res/host/stream"
cp watcher display palm-peer palm-push palm-webpush "$res/host/"
bash peer/notices.sh mac > "$res/NOTICES.txt"
codesign --force --sign "${PALM_SIGN_IDENTITY:--}" "$out"
codesign --verify --strict "$out"
if [[ ${2:-} == --test-only ]]; then
    echo '仅供隔离测试，未检查授权兼容性，请勿覆盖已安装的掌桌。' >&2
else
    bash mac/check-update.sh "$out"
fi
[[ ! -e "$destination" && ! -L "$destination" ]]
mv "$out" "$destination"
