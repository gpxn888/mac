import unittest
from unittest.mock import Mock, patch

from lan_listener import LanListener, alias


class LANTests(unittest.TestCase):
    def setUp(self):
        self.old = Mock(server_address=('192.168.1.3',18996), server_port=18996)
        self.next = Mock(server_address=('10.0.0.4',18996), server_port=18996)
        self.publish = Mock()
        self.factory = Mock(return_value=self.next)
        self.lan = LanListener(self.old,self.factory,self.publish,'fixture','en1')

    @patch('lan_listener.sp.Popen')
    def test_follow_and_retry(self, spawn):
        spawn.return_value.poll.return_value = None
        self.lan.refresh('192.168.1.3')
        self.lan.refresh('192.168.1.3')
        spawn.assert_called_once()
        self.publish.assert_not_called()
        self.lan.refresh(None)
        self.publish.assert_called_once_with(None,None)
        self.old.server_close.assert_called_once()
        spawn.return_value.terminate.assert_called_once()
        self.factory.side_effect = [OSError('not bound yet'),self.next]
        with self.assertRaises(OSError):
            self.lan.refresh('10.0.0.4')
        self.assertIsNone(self.lan.server)
        self.lan.refresh('10.0.0.4')
        self.factory.assert_called_with(('10.0.0.4',18996))
        self.publish.assert_called_with(self.next,'10.0.0.4')
        self.assertEqual(spawn.call_args.args[0][-2:],[alias('fixture')+'.local','10.0.0.4'])
        self.assertNotIn('fixture',str(spawn.call_args))

    @patch('lan_listener.address')
    def test_no_implicit_interface_switch(self, address):
        address.return_value = None
        self.lan.closed = Mock()
        self.lan.closed.is_set.side_effect = [False,True]
        self.lan.watch()
        address.assert_called_once_with(('en1',))
        self.factory.assert_not_called()
