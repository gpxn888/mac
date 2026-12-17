"""Local, bounded handshake history. No device, app, IP or request data."""
import threading
import time
from collections import deque


class Health:
    def __init__(self):
        self.lock = threading.Lock()
        self.events = deque(maxlen=48)

    def note(self, stage, started=None):
        now = time.monotonic()
        elapsed = None if started is None else round((now-started)*1000)
        with self.lock:
            self.events.append((now,stage,elapsed))

    def snapshot(self):
        now = time.monotonic()
        with self.lock:
            return [dict(ago=round(now-t),stage=s,ms=ms)
                    for t,s,ms in self.events if now-t < 600]


def remote_catalog(result):
    # The iOS grid already requests 160px icons for the visible cells.
    # Leave the first few previews in place until those requests finish.
    for app in result.get('apps', [])[8:]:
        app.pop('icon', None)
