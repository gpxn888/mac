"""One paired WebRTC link. The helper can only forward to the local TLS listener."""
import json
import select
import socket
import subprocess
import threading


class Peer:
    def __init__(self, host, port):
        self.host, self.port = host, port
        self.proc = None
        self.lock = threading.Lock()

    def stop(self):
        with self.lock:
            self._close()

    def _close(self):
        if self.proc:
            p, self.proc = self.proc, None
            p.terminate()
            try:
                p.wait(1)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
            p.stdin.close()
            p.stdout.close()

    def answer(self, offer):
        if not isinstance(offer, dict) or offer.get('type') != 'offer':
            return {}
        with self.lock:
            self._close()
            try:
                stun = socket.gethostbyname(self.host)
                self.proc = p = subprocess.Popen(['./palm-peer'], stdin=subprocess.PIPE,
                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
                request = dict(port=self.port, stun=stun, offer=offer)
                p.stdin.write(json.dumps(request).encode()+b'\n')
                p.stdin.flush()
                if select.select([p.stdout], [], [], 5)[0]:
                    return {'answer': json.loads(p.stdout.readline(100000))}
            except (OSError, ValueError):
                pass
            self._close()
            return {}
