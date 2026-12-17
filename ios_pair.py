"""One QR per request. The visible code never contains a reusable network grant."""
import json
import secrets
import socket
import subprocess
import sys
import time
from pathlib import Path
from relay import Pairing


class IOSPair(Pairing):
    def __init__(self, state, pin):
        super().__init__(state, pin)
        self.path = state/'iphone-pair.json'
        self.pending = None

    def invite(self, network):
        ticket = secrets.token_urlsafe(32)
        self.pending = ticket, time.monotonic()+180
        return dict(network, ticket=ticket)

    def exchange(self, code):
        if not self.pending or not isinstance(code, str) or not code.isascii():
            return None
        ticket, expiry = self.pending
        if time.monotonic() >= expiry or not secrets.compare_digest(ticket, code):
            return None
        self.pending = None
        return self.issue()


def show():
    data = b''
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(6)
        client.connect(str(Path.home()/'.local/share/palmdesk/reconnect.sock'))
        client.sendall(b'ios!')
        while part := client.recv(1024):
            data += part
    if not data.startswith(b'{') or 'ticket' not in json.loads(data):
        sys.exit('请先停止旧版或 USB 服务，再双击「掌桌 iOS.command」')
    subprocess.run(['swift', 'PairQR.swift'], input=b'palmdesk1:'+data+b'\n', check=True)


if __name__ == '__main__':
    show()
