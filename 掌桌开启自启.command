#!/bin/zsh
set -eu
cd "${0:A:h}"
if [[ -s "$HOME/.local/share/palmdesk/relay-host" ]]; then
  exec /usr/bin/python3 login_service.py enable --relay
fi
exec /usr/bin/python3 login_service.py enable
