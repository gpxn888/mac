#!/bin/zsh
set -eu
cd "${0:A:h}"
[[ -s "$HOME/.local/share/palmdesk/relay-host" ]] || { echo "请先配置 relay-host 并验证 SSH 主机密钥"; exit 1; }
if [[ ! -x palm-peer || peer/main.go -nt palm-peer || peer/go.mod -nt palm-peer ]]; then
  ./peer/build.sh mac || echo "直连组件编译失败，将使用中继"
fi
echo "开启免 VPN 异地连接，VPS 转发 TCP 18996，UDP 18996 用于直连协商。停止本服务可关闭转发。"
if [[ "${1:-}" == --iphone ]]; then
  exec ./掌桌网络.command "$(ipconfig getifaddr en0 || ipconfig getifaddr en1 || true)" --relay --ios
fi
exec ./掌桌网络.command "${1:-$(ipconfig getifaddr en0 || ipconfig getifaddr en1 || true)}" --relay
