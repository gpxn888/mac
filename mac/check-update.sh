#!/bin/bash
# Run before stopping the service, including for prebuilt archives.
set -euo pipefail
candidate=${1:?provide the candidate app}
installed=${2:-/Applications/掌桌.app}
verify_palm_app() {
    /usr/bin/codesign --verify --strict "$1"
    [[ $(/usr/bin/plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist") == local.palmdesk.host ]]
}
verify_palm_app "$candidate"
if [[ ! -e "$installed" && ! -L "$installed" ]]; then exit 0; fi
verify_palm_app "$installed"
# For ad hoc signatures the implicit designated requirement is a cdhash.
# Ask codesign to evaluate the requirement, including certificate constraints.
requirement=$(/usr/bin/codesign -dr - "$installed" 2>&1 | sed -n 's/^#\{0,1\} *designated => //p')
[[ -n "$requirement" ]] || exit 1
if ! /usr/bin/codesign --verify --strict "-R=$requirement" "$candidate"; then
    echo '更新包与已安装掌桌的签名不兼容，录屏和辅助功能授权可能失效。保留当前服务和应用。' >&2
    exit 3
fi
