#!/bin/zsh
set -eu
cd "${0:A:h}"
[[ -s "$HOME/.local/share/palmdesk/relay-host" ]] || { echo "请先配置 relay-host 并验证 SSH 主机密钥"; exit 1; }
echo "开启免 VPN 异地连接，VPS 转发 TCP 18996。停止本服务可关闭转发。"
exec ./掌桌网络.command "${1:-$(ipconfig getifaddr en0 || ipconfig getifaddr en1 || true)}" --relay
