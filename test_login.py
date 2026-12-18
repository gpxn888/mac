import unittest
from types import SimpleNamespace
from unittest.mock import patch
import login_service as service


class LoginTests(unittest.TestCase):
    def test_definition(self):
        job=service.definition(False)
        self.assertTrue(job['RunAtLoad'])
        self.assertNotIn('KeepAlive',job)
        self.assertEqual(job['LimitLoadToSessionType'],'Aqua')
        self.assertNotIn('--relay',job['ProgramArguments'])
        self.assertIn('--relay',service.definition(True)['ProgramArguments'])

    def test_no_duplicate_host(self):
        with patch('login_service.running',return_value=True),patch('login_service.os.execv') as run:
            service.start(True)
            run.assert_not_called()

    def test_private_address(self):
        with patch('login_service.sp.run',side_effect=[SimpleNamespace(stdout='203.0.113.1'),SimpleNamespace(stdout='192.168.2.1')]):
            self.assertEqual(service.address(),'192.168.2.1')

    def test_wait_for_network_without_qr(self):
        with patch('login_service.running',return_value=False),patch('login_service.address',side_effect=[None,'10.0.0.1']),patch('login_service.time.sleep') as wait,patch('login_service.os.execv') as run:
            service.start(False)
            wait.assert_called_once()
            args=run.call_args[0][1]
            self.assertIn('--quiet-login',args)
            self.assertNotIn('--relay',args)
