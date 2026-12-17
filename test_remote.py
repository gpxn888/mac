import io
import socket
import struct
import unittest
from types import SimpleNamespace
from live_host import LiveHost
from connection_health import Health, remote_catalog
from stun_binding import binding


class RemoteTests(unittest.TestCase):
    def test_remote_catalog(self):
        response=dict(apps=[dict(id=i,icon="sample") for i in range(30)])
        remote_catalog(response)
        self.assertEqual([app['id'] for app in response['apps']],list(range(30)))
        self.assertEqual(sum('icon' in a for a in response['apps']),8)

    def test_handshake_retention(self):
        from unittest.mock import patch
        h=Health()
        with patch('connection_health.time.monotonic', return_value=1):
            for i in range(60): h.note('tls',0.1)
            self.assertEqual(len(h.snapshot()),48)
            self.assertEqual(h.snapshot()[0],dict(stage="tls",ago=0,ms=900))
        with patch('connection_health.time.monotonic', return_value=602):
            self.assertFalse(h.snapshot())

    def test_binding_only(self):
        req = bytes.fromhex('000100002112a442') + b'0123456789ab'
        addr = ('192.0.2.3', 45678)
        reply = binding(req, addr)
        self.assertEqual(reply[4:20], req[4:20])
        self.assertEqual(reply[:4], bytes.fromhex('0101000c'))
        self.assertEqual(reply[20:26], bytes.fromhex('002000080001'))
        port, ip = struct.unpack('!HI', reply[26:])
        self.assertEqual(port ^ 0x2112, addr[1])
        self.assertEqual(ip ^ 0x2112a442, int.from_bytes(socket.inet_aton(addr[0]), 'big'))
        for bad in (b'', req+b'x', b'xx'+req[2:], req[:4]+bytes(16)):
            self.assertIsNone(binding(bad, addr))

    def test_feedback_bounded(self):
        host = object.__new__(LiveHost)
        host.producer = SimpleNamespace(stdin=io.BytesIO())
        host.rate, host.ceiling = 3200000, 5400000
        for delay in (None, -1, True, '1', 75):
            host.feedback(delay)
        self.assertEqual(host.producer.stdin.getvalue(), b'')
        host.feedback(160)
        self.assertEqual(host.rate, 2720000)
        for i in range(32):
            host.feedback(400)
        self.assertEqual(host.rate, 950000)
        for i in range(32):
            host.feedback(10)
        self.assertEqual(host.rate, host.ceiling)
        self.assertTrue(host.producer.stdin.getvalue().endswith(b'5400000\n'))
        host.producer.stdin=None
        host.feedback(900)
        self.assertEqual(host.rate, host.ceiling)


if __name__ == '__main__':
    unittest.main()
