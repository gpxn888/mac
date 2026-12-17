#!/bin/zsh
# Start the iPhone host with remote signalling, or reuse the existing host.
set -eu
cd "${0:A:h}"
if [[ -S "$HOME/.local/share/palmdesk/reconnect.sock" ]]; then
  exec /usr/bin/python3 ios_pair.py --require-relay
fi
exec ./掌桌异地.command --iphone
