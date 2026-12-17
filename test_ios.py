import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from ios_pair import IOSPair
from relay import Pairing


class IOSPairTests(unittest.TestCase):
    def test_isolated_one_use(self):
        with tempfile.TemporaryDirectory() as tmp:
            state = Path(tmp)
            android = Pairing(state, 'cert')
            saved = android.issue()
            ios = IOSPair(state, 'cert')
            first = ios.invite({})['ticket']
            second = ios.invite({})['ticket']
            for invalid in (None, first, b'', '掌桌', ''):
                self.assertIsNone(ios.exchange(invalid))
            grant = ios.exchange(second)
            self.assertTrue(IOSPair(state, 'cert').valid(grant))
            self.assertIsNone(ios.exchange(second))
            self.assertFalse(IOSPair(state, 'new').valid(grant))
            self.assertFalse(ios.valid(saved))
            self.assertFalse(android.valid(grant))
            ios.revoke()
            self.assertFalse(ios.valid(grant))
            self.assertTrue(android.valid(saved))

    def test_timeout(self):
        with tempfile.TemporaryDirectory() as tmp:
            ios = IOSPair(Path(tmp), 'cert')
            with patch('ios_pair.time.monotonic', side_effect=[0, 180]):
                self.assertIsNone(ios.exchange(ios.invite({})['ticket']))
