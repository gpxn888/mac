"""Mac to iOS USB multiplexing. Carry the existing pinned TLS protocol unchanged."""
import contextlib
import plistlib
import socket
import struct
import threading


def exact(s, n):
    data=bytearray()
    while len(data)<n:
        part=s.recv(n-len(data))
        if not part:raise ConnectionError('disconnected')
        data.extend(part)
    return bytes(data)


def mux(command, **options):
    s=socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        s.settimeout(2)
        s.connect('/var/run/usbmuxd')
        data=plistlib.dumps(dict(MessageType=command,ClientVersionString='PalmDesk',ProgName='PalmDesk',
                                  kLibUSBMuxVersion=3,**options))
        s.sendall(struct.pack('<IIII',16+len(data),1,8,1)+data)
        size,version,kind,tag=struct.unpack('<IIII',exact(s,16))
        if (version,kind,tag)!=(1,8,1) or not 16<size<2**20:raise ValueError()
        reply=plistlib.loads(exact(s,size-16))
        if reply.get('Number',0)!=0:raise ConnectionRefusedError()
        return s,reply
    except Exception:
        s.close()
        raise


def devices():
    s,reply=mux('ListDevices')
    s.close()
    return [d['DeviceID'] for d in reply.get('DeviceList',[])
            if d.get('Properties',{}).get('ConnectionType')=='USB']


def pipe(a,b):
    def copy(src,dst):
        try:
            while chunk:=src.recv(65536):dst.sendall(chunk)
        except OSError:pass
        finally:
            for sock in (src,dst):
                with contextlib.suppress(OSError):sock.shutdown(socket.SHUT_RDWR)
    thread=threading.Thread(target=copy,args=(a,b),daemon=True)
    thread.start()
    copy(b,a)
    thread.join()


class Cable:
    def __init__(self, pair, port):
        self.pair=pair
        self.port=port
        self.closed=threading.Event()
        self.slots=threading.BoundedSemaphore(8)
        self.lock=threading.Lock()
        self.tunnels={}
        self.current=None
        # An old mux tunnel can remain half-open after switching routes.
        # Let a second worker service the next TLS client independently.
        for _ in range(2):
            threading.Thread(target=self.listen,daemon=True).start()

    def select_device(self,device):
        # usbmux assigns a new ID on reattachment. Half-open pipes from
        # the old attachment must not occupy all TLS slots indefinitely.
        with self.lock:
            self.current=device
            stale=[s for s,owner in self.tunnels.items() if owner!=device]
        for s in stale:
            with contextlib.suppress(OSError):s.shutdown(socket.SHUT_RDWR)

    def listen(self):
        while not self.closed.is_set():
            retry=0.45
            try:
                ids=devices() if self.pair.active_digest() else []
                if len(ids)==1:
                    self.select_device(ids[0])
                    retry=0.35
                    wire,_=mux('Connect',DeviceID=ids[0],PortNumber=socket.htons(48996))
                    try:
                        wire.settimeout(4)
                        if exact(wire,6)!=b'PDUSB1':raise ValueError()
                        with self.lock:
                            if self.current!=ids[0] or not self.slots.acquire(False):raise ConnectionRefusedError()
                            self.tunnels[wire]=ids[0]
                    except Exception:
                        wire.close()
                        raise
                    threading.Thread(target=self.serve_wire,args=(wire,),daemon=True).start()
                    continue
            except (OSError,ValueError,KeyError,TypeError,AttributeError,plistlib.InvalidFileException):pass
            self.closed.wait(retry)

    def serve_wire(self,wire):
        try:self.connect(wire)
        finally:
            with self.lock:self.tunnels.pop(wire,None)
            self.slots.release()

    def connect(self,wire):
        try:
            with wire,socket.create_connection(('127.0.0.1',self.port),timeout=2) as tls:
                tls.settimeout(None)
                wire.settimeout(None)
                pipe(wire,tls)
        except OSError:pass
