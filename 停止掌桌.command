#!/bin/zsh
exec /usr/bin/python3 - <<'PY'
from pathlib import Path
import socket
with socket.socket(socket.AF_UNIX) as client:
    client.settimeout(4)
    try:
        client.connect(str(Path.home()/'.local/share/palmdesk/reconnect.sock'))
        client.sendall(b'stop')
        print(client.recv(512).decode())
    except (ConnectionRefusedError,FileNotFoundError):
        print('掌桌服务未运行')
PY
