#!/bin/bash
# Re-sign locally with the development key matching an installed provisioning profile.
set -euo pipefail
umask 077
if [[ $# != 1 ]]; then echo '用法：bash ios/sign.sh /路径/开发描述文件.mobileprovision'; exit 2; fi
profile=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
cd "$(dirname "$0")"
[[ -s PalmDesk.ipa ]] || { echo '请将发布页的 PalmDesk.ipa 放在 ios 目录'; exit 1; }
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT
unzip -qo PalmDesk.ipa -d "$tmp"
app="$tmp/Payload/PalmDesk.app"
security cms -D -i "$profile" > "$tmp/profile.plist"
cp "$profile" "$app/embedded.mobileprovision"
identity=$(/usr/bin/python3 - "$tmp" <<'PY'
import datetime, hashlib, plistlib, subprocess, sys
from pathlib import Path
root=Path(sys.argv[1])
p=plistlib.loads((root/'profile.plist').read_bytes())
if p['ExpirationDate'] <= datetime.datetime.utcnow() or not p.get('ProvisionedDevices') or 'iOS' not in p['Platform']:
    sys.exit('请提供有效、包含目标 iOS 设备的开发描述文件')
keys=subprocess.check_output(['security','find-identity','-v','-p','codesigning'],text=True)
for cert in p['DeveloperCertificates']:
    identity=hashlib.sha1(cert).hexdigest().upper()
    if identity in keys: break
else: sys.exit('钥匙串中未找到与描述文件匹配的有效签名证书和私钥')
ent=p['Entitlements']
prefix,bundle=ent['application-identifier'].split('.',1)
bundle=bundle.replace('*','palmdesk.ios')
info=root/'Payload/PalmDesk.app/Info.plist'
values=plistlib.loads(info.read_bytes())
values['CFBundleIdentifier']=bundle
info.write_bytes(plistlib.dumps(values))
app=prefix+'.'+bundle
(root/'sign.plist').write_bytes(plistlib.dumps({'application-identifier':app,
    'com.apple.developer.team-identifier':ent['com.apple.developer.team-identifier'],
    'keychain-access-groups':[app]}))
print(identity)
PY
)
codesign -f -s "$identity" --timestamp=none --entitlements "$tmp/sign.plist" --generate-entitlement-der "$app"
codesign --verify --strict "$app"
(cd "$tmp" && zip -qr PalmDesk-signed.ipa Payload)
mv "$tmp/PalmDesk-signed.ipa" .
echo '本机已签名：ios/PalmDesk-signed.ipa，仅供描述文件中登记的设备使用。'
