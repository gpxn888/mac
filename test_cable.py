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
