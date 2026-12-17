#!/bin/zsh
# Forward only the pinned HTTPS listener. No SSH server configuration changes.
set -eu
cd "${0:A:h}"
config="$HOME/.local/share/palmdesk/relay-host"
if [[ ! -s "$config" ]]; then
  echo "请先把 SSH 目标（user@host）写入 $config"
  exit 1
fi
target="$(cat "$config")"
host="${1:-$(ipconfig getifaddr en0 || ipconfig getifaddr en1 || true)}"
[[ "$host" == <->.<->.<->.<-> ]] || { echo "请指定本机局域网 IPv4"; exit 1; }
lsof -nP -iTCP@"$host":18996 -sTCP:LISTEN >/dev/null || { echo "请先启动掌桌网络"; exit 1; }
echo "请求中继回环转发掌桌 HTTPS。按 Control+C 关闭异地入口。"
exec /usr/bin/ssh -N -T -o BatchMode=yes -o StrictHostKeyChecking=yes -o ExitOnForwardFailure=yes \
 -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -o ControlMaster=no -o ControlPath=none \
 -R "127.0.0.1:18996:$host:18996" -- "$target"
