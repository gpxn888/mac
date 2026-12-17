import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch
from relay import Pairing, Relay


class RelayTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.pair = Pairing(self.root, 'A')

    def test_persistence_and_replacement(self):
        first = self.pair.issue()
        self.assertNotIn(first, self.pair.path.read_text())
        self.assertEqual(self.pair.path.stat().st_mode & 0o777, 0o600)
        self.assertTrue(Pairing(self.root, 'A').valid(first))
        self.assertFalse(Pairing(self.root, 'B').valid(first))
        second = self.pair.issue()
        self.assertFalse(self.pair.valid(first))
        self.assertTrue(self.pair.valid(second))
        self.pair.revoke()
        self.assertFalse(self.pair.valid(second))

    def test_expired_or_missing(self):
        grant = self.pair.issue()
        for value in [None, '', 0, [], '🙂'*43, 'a'*43]:
            self.assertFalse(self.pair.valid(value))
        with patch('relay.time.time', return_value=time.time()+91*86400):
            self.assertFalse(self.pair.valid(grant))
        self.pair.path.write_text('{')
        self.assertFalse(self.pair.valid(grant))

    def test_forward_only_to_tls_port(self):
        r = Relay('user@example.org', 34567)
        self.assertEqual(r.host, 'example.org')
        self.assertEqual(r.cmd[r.cmd.index('-R')+1], '0.0.0.0:18996:127.0.0.1:34567')
        self.assertIn('-oStrictHostKeyChecking=yes', r.cmd)
        with self.assertRaises(ValueError):
            Relay('example.org -p 22', 34567)


if __name__ == '__main__':
    unittest.main()
