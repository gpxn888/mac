import io
import unittest
from types import SimpleNamespace
from live_host import LiveHost,PROFILES,limits_for


class QualityTests(unittest.TestCase):
    def test_legacy_and_auto(self):
        for profile,limits in PROFILES.items():
            self.assertEqual(limits_for(dict(profile=profile)),limits)
        for profile,edge in [('direct',1920),('remote',1280),('lan',2880),('usb',2880)]:
            self.assertEqual(limits_for(dict(profile=profile,quality='auto'))[0],edge)

    def test_stream_limits(self):
        for profile in ['direct','remote','lan','usb']:
            for name,cap in [('low',960),('standard',1280),('high',1920),('retina',2880)]:
                edge,fps,rate=limits_for(dict(profile=profile,quality=name))
                self.assertEqual(edge,cap)
                self.assertLessEqual(fps,PROFILES[profile][1])
                self.assertLessEqual(rate,9500000)

    def test_adaptive_bounds(self):
        h=LiveHost.__new__(LiveHost)
        h.producer=SimpleNamespace(stdin=io.BytesIO())
        h.minimum=712500
        h.ceiling=h.rate=950000
        for _ in range(12):h.feedback(420)
        self.assertEqual(h.rate,h.minimum)
        for _ in range(12):h.feedback(20)
        self.assertEqual(h.rate,h.ceiling)
