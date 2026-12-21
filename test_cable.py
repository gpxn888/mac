import socket
import threading
import unittest
from unittest.mock import patch
import cable

class CableTests(unittest.TestCase):
    def test_usb_only(self):
        entries=[dict(DeviceID=5,Properties=dict(ConnectionType='USB')),
                 dict(DeviceID=7,Properties=dict(ConnectionType='Network'))]
        with patch('cable.mux',return_value=(socket.socket(),dict(DeviceList=entries))):
            self.assertEqual(cable.devices(),[5])

    def test_reattach_retires_stale_pipes_only(self):
        host=cable.Cable.__new__(cable.Cable)
        host.lock=threading.Lock()
        stale,a=socket.socketpair()
        current,b=socket.socketpair()
        with stale,a,current,b:
            host.tunnels={stale:5,current:9};host.waiting={}
            host.select_device(9)
            a.settimeout(1);b.settimeout(1)
            self.assertEqual(a.recv(1),b'')
            current.sendall(b'x')
            self.assertEqual(b.recv(1),b'x')

    def test_mux_detach_closes_waiting_and_active_sockets(self):
        import plistlib,struct
        host=cable.Cable.__new__(cable.Cable)
        host.lock=threading.Lock()
        host.discovery=threading.Lock()
        host.changed=threading.Event()
        host.closed=threading.Event()
        host.current=42
        reader,writer=socket.socketpair()
        idle,a=socket.socketpair()
        live,b=socket.socketpair()
        with reader,writer,idle,a,live,b,patch('cable.mux',return_value=(reader,{})):
            host.waiting={idle:42}
            host.tunnels={live:42}
            t=threading.Thread(target=host.watch_devices,daemon=True)
            t.start()
            try:
                msg=plistlib.dumps(dict(MessageType='Detached',DeviceID=42))
                writer.sendall(struct.pack('<IIII',16+len(msg),1,8,0)+msg)
                self.assertTrue(host.changed.wait(2))
                self.assertIsNone(host.current)
                for socket_end in (a,b):
                    socket_end.settimeout(1)
                    self.assertEqual(socket_end.recv(1),b'')
            finally:
                host.closed.set()
                writer.close()
                t.join(2)

    def test_pipe(self):
        a,b=socket.socketpair()
        c,d=socket.socketpair()
        with a,b,c,d:
            t=threading.Thread(target=cable.pipe,args=(b,c),daemon=True)
            t.start()
            a.settimeout(2)
            d.settimeout(2)
            for one,two in ((a,d),(d,a)):
                payload=bytes(range(256))*256
                sender=threading.Thread(target=one.sendall,args=(payload,))
                sender.start()
                self.assertEqual(cable.exact(two,len(payload)),payload)
                sender.join(2)
            d.shutdown(socket.SHUT_RDWR)
            t.join(3)
            self.assertFalse(t.is_alive())

    def test_stalled_mux_does_not_block_switch(self):
        idle,stuck=socket.socketpair()
        wire,phone=socket.socketpair()
        opened=threading.Event()
        joined=threading.Event()
        attempts=iter([idle,wire])
        def attach(*args,**kwargs):
            sock=next(attempts,None)
            if sock is None:raise ConnectionRefusedError()
            if sock is idle:opened.set()
            return sock,{}
        def connected(_,sock):
            joined.set()
            sock.close()
        with idle,stuck,wire,phone,patch('cable.devices',return_value=[1]), \
                patch('cable.mux',side_effect=attach),patch.object(cable.Cable,'connect',connected):
            from unittest.mock import Mock
            host=cable.Cable(Mock(),1,events=False)
            try:
                self.assertTrue(opened.wait(1))
                phone.sendall(b'PDUSB1')
                self.assertTrue(joined.wait(1))
            finally:
                host.closed.set()
                stuck.close()
