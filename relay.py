"""Private pairing state and a supervised reverse tunnel for PalmDesk."""
import hashlib
import json
import os
import re
import shlex
from pathlib import Path
import secrets
import subprocess
import threading
import time


def fingerprint(value):
    return hashlib.sha256(value.encode()).hexdigest()


class Pairing:
    def __init__(self, directory, pin):
        self.path = directory / 'network-pair.json'
        self.pin = pin

    def issue(self):
        grant = secrets.token_urlsafe(32)
        record = dict(pin=self.pin, digest=fingerprint(grant), until=time.time()+90*86400)
        tmp = self.path.with_suffix('.new')
        tmp.unlink(missing_ok=True)
        with tmp.open('x') as file:
            os.chmod(tmp, 0o600)
            json.dump(record, file)
        os.replace(tmp, self.path)
        return grant

    def valid(self, grant):
        return (isinstance(grant, str) and len(grant)==43 and grant.isascii() and
                secrets.compare_digest(fingerprint(grant), self.active_digest()))

    def active_digest(self):
        try:
            record = json.loads(self.path.read_text())
            if record['pin'] != self.pin or time.time() >= record['until']:
                return ''
            return record['digest'] if isinstance(record['digest'], str) else ''
        except (OSError, ValueError, KeyError, TypeError):
            return ''

    def revoke(self):
        self.path.unlink(missing_ok=True)


class Relay:
    def __init__(self, target, local_port):
        if not re.fullmatch(r'(?:[\w.-]+@)?[a-zA-Z0-9][a-zA-Z0-9.-]*', target):
            raise ValueError('请检查 relay-host 中的 SSH 目标')
        self.host = target.split('@')[-1]
        self.stop = threading.Event()
        self.thread = threading.Thread(target=self.run, daemon=True)
        # stdin is a pipe owned only by the host process. EOF ends the remote
        # command and the forward even if the host dies without running close().
        helper = Path(__file__).with_name('stun_binding.py').read_text()
        remote = 'python3 -c ' + shlex.quote(helper) + ' || cat >/dev/null'
        self.cmd = ['/usr/bin/ssh', '-T', '-oBatchMode=yes', '-oStrictHostKeyChecking=yes',
                    '-oForwardAgent=no', '-oForwardX11=no', '-oControlPath=none',
                    '-oExitOnForwardFailure=yes', '-oConnectTimeout=8',
                    '-oServerAliveInterval=12', '-oServerAliveCountMax=2',
                    '-R', f'0.0.0.0:18996:127.0.0.1:{local_port}', '--', target, remote]

    def run(self):
        delay = 2
        while not self.stop.is_set():
            start = time.monotonic()
            try:
                with subprocess.Popen(self.cmd, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL,
                                      stderr=subprocess.DEVNULL) as proc:
                    while proc.poll() is None:
                        try:
                            proc.stdin.write(b'.')
                            proc.stdin.flush()
                        except OSError:
                            proc.terminate()
                            break
                        if self.stop.wait(10):
                            proc.terminate()
                            try:
                                proc.wait(timeout=3)
                            except subprocess.TimeoutExpired:
                                proc.kill()
                            return
            except OSError:
                pass
            if time.monotonic()-start > 60:
                delay = 2
            print('异地隧道断开，稍后重连', flush=True)
            self.stop.wait(delay)
            delay = min(20, delay*2)

    def close(self):
        self.stop.set()
        self.thread.join(5)
