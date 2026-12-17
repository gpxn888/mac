#!/bin/zsh
set -eu
cd "${0:A:h}"
host="${1:-$(ipconfig getifaddr en0 || ipconfig getifaddr en1 || true)}"
if [[ -z "$host" ]]; then
  read 'host?请输入 Mac 的局域网 IPv4 地址：'
fi
exec ./掌桌原生.command --lan "$host" "${@:2}"
