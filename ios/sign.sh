#!/bin/bash
# Local signing for both the host and its embedded ActivityKit extension.
set -euo pipefail
umask 077
if [[ $# != 2 ]]; then echo '用法：bash ios/sign.sh 主应用.mobileprovision 灵动岛.mobileprovision'; exit 2; fi
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT
cp "$1" "$tmp/main.mobileprovision"
cp "$2" "$tmp/island.mobileprovision"
cd "$(dirname "$0")"
unzip -qo PalmDesk.ipa -d "$tmp"
app="$tmp/Payload/PalmDesk.app"
ext="$app/PlugIns/PalmIsland.appex"
for type in main island;do security cms -D -i "$tmp/$type.mobileprovision" > "$tmp/$type.plist";done
identity=$(/usr/bin/python3 - "$tmp" <<'PY'
import datetime, hashlib, plistlib, subprocess, sys
from pathlib import Path
root=Path(sys.argv[1])
app=root/'Payload/PalmDesk.app'
keys=subprocess.check_output(['security','find-identity','-v','-p','codesigning'],text=True)
certs=None
for name,path in [('main',app),('island',app/'PlugIns/PalmIsland.appex')]:
    p=plistlib.loads((root/(name+'.plist')).read_bytes())
    if p['ExpirationDate'] <= datetime.datetime.utcnow() or not p.get('ProvisionedDevices') or 'iOS' not in p['Platform']:
        sys.exit('需要有效、包含目标设备的 iOS 开发描述文件')
    ids={hashlib.sha1(cert).hexdigest().upper() for cert in p['DeveloperCertificates']}
    certs=ids if certs is None else certs & ids
    ent=p['Entitlements']
    team=ent['com.apple.developer.team-identifier']
    prefix,bundle=ent['application-identifier'].split('.',1)
    if name=='main':
        main=bundle=bundle.replace('*','palmdesk.ios')
        owner=team
        devices=set(p['ProvisionedDevices'])
    else:
        if bundle.endswith('*') and (main+'.island').startswith(bundle[:-1]):bundle=main+'.island'
        if not bundle.startswith(main+'.') or '*' in bundle or owner!=team or not devices.intersection(p['ProvisionedDevices']):
            sys.exit('两份描述文件的团队、设备或应用标识不匹配')
    info=path/'Info.plist'
    values=plistlib.loads(info.read_bytes())
    values['CFBundleIdentifier']=bundle
    info.write_bytes(plistlib.dumps(values))
    identifier=prefix+'.'+bundle
    opts={'application-identifier':identifier,'com.apple.developer.team-identifier':team,'keychain-access-groups':[identifier]}
    if name=='main' and 'aps-environment' in ent:opts['aps-environment']=ent['aps-environment']
    (root/(name+'.sign')).write_bytes(plistlib.dumps(opts))
    (path/'embedded.mobileprovision').write_bytes((root/(name+'.mobileprovision')).read_bytes())
identity=next((i for i in certs if i in keys),None)
if not identity:sys.exit('请在钥匙串中安装与两份描述文件匹配的证书和私钥')
print(identity)
PY
)
codesign -f -s "$identity" --timestamp=none --entitlements "$tmp/island.sign" --generate-entitlement-der "$ext"
codesign -f -s "$identity" --timestamp=none --entitlements "$tmp/main.sign" --generate-entitlement-der "$app"
codesign --verify --strict --deep "$app"
(cd "$tmp" && zip -qr PalmDesk-signed.ipa Payload)
mv "$tmp/PalmDesk-signed.ipa" .
echo '已签名：ios/PalmDesk-signed.ipa'
