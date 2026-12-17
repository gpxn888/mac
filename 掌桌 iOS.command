#!/bin/zsh
set -eu
cd "${0:A:h}"
if [[ -S "$HOME/.local/share/palmdesk/reconnect.sock" ]]; then
  exec /usr/bin/python3 ios_pair.py
fi
exec ./掌桌网络.command "${1:-$(ipconfig getifaddr en0 || ipconfig getifaddr en1 || true)}" --ios
