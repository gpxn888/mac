"""Follow the selected physical LAN without restarting the other transports."""
import hashlib
import subprocess as sp
import threading

from login_service import address


def alias(pin):
    return 'pd-'+hashlib.sha256(pin.encode('ascii')).hexdigest()[:16]


class LanListener:
    def __init__(self, server, factory, publish, pin, interface):
        self.server = server
        self.port = server.server_port
        self.factory = factory
        self.publish = publish
        self.interface = interface
        self.name = alias(pin)
        self.record = None
        self.closed = threading.Event()
        self.thread = threading.Thread(target=self.watch, daemon=True)

    def advertise(self, host):
        if self.record:
            self.record.terminate()
            self.record.wait()
            self.record = None
        if host:
            try:
                self.record = sp.Popen(['/usr/bin/dns-sd','-P',self.name,'_palmdesk._tcp','local',
                                        str(self.port),self.name+'.local',host],
                                       stdout=sp.DEVNULL, stderr=sp.DEVNULL)
            except OSError:
                pass  # Numeric addresses still work without Bonjour.

    def refresh(self, host):
        old = self.server
        if host == (old.server_address[0] if old else None):
            if host and (not self.record or self.record.poll() is not None):
                self.advertise(host)
            return
        if old:
            self.publish(None, None)
            self.server = None
            self.advertise(None)
            old.shutdown()
            old.server_close()
        if host:
            server = self.factory((host,self.port))
            self.server = server
            self.publish(server,host)
            threading.Thread(target=server.serve_forever,daemon=True).start()
            self.advertise(host)

    def watch(self):
        while not self.closed.is_set():
            try:
                self.refresh(address((self.interface,)))
            except (OSError,sp.TimeoutExpired):
                pass  # DHCP and socket availability can change between reads.
            self.closed.wait(3)

    def close(self):
        self.closed.set()
        self.thread.join()
        self.advertise(None)
