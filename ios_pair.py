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


def check_invite(data, require_relay):
    if not data.startswith(b'{') or 'ticket' not in json.loads(data):
        raise SystemExit('请先运行「停止掌桌.command」，再启动 iPhone 服务。')
    invite = json.loads(data)
    if require_relay and not invite.get('remote'):
        raise SystemExit('当前只启动了局域网服务。请先运行「停止掌桌.command」，再打开「掌桌 iPhone 异地.command」。')
    # A sleeping Mac can wake up on a different Wi-Fi. Never display a QR
    # pointing at an address that no longer belongs to a local interface.
    try:
        socket.inet_pton(socket.AF_INET, invite['host'])
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
            probe.bind((invite['host'], 0))
    except (OSError, KeyError, TypeError):
        raise SystemExit('Mac 地址已改变。请先运行「停止掌桌.command」，再启动掌桌重新扫码。')


def show(require_relay=False):
    data = b''
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(6)
        client.connect(str(Path.home()/'.local/share/palmdesk/reconnect.sock'))
        client.sendall(b'ios!')
        while part := client.recv(1024):
            data += part
    check_invite(data, require_relay)
    subprocess.run(['swift', 'PairQR.swift'], input=b'palmdesk1:'+data+b'\n', check=True)


if __name__ == '__main__':
    show("--require-relay" in sys.argv)
