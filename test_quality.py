import io
import unittest
from types import SimpleNamespace
from live_host import LiveHost,PROFILES,limits_for


class QualityTests(unittest.TestCase):
    def test_fit_correction_only_when_requested(self):
        from live_host import fit_extension
        frame=dict(width=640,height=900)
        size=[450,900]
        self.assertEqual(fit_extension(frame,size,.5),(640,1280))
        self.assertEqual(fit_extension(dict(width=450,height=1100),size,.5),(550,1100))
        self.assertIsNone(fit_extension(dict(frame,childWindow=True),size,.5))
        self.assertIsNone(fit_extension(dict(width=450,height=900),size,.5))
        for bad in (None,False,0,'1',float('nan'),999):
            self.assertIsNone(fit_extension(frame,size,bad))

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


class PreparedStreamTests(unittest.TestCase):
    def setUp(self):
        from threading import Lock
        from unittest.mock import Mock
        self.host=LiveHost.__new__(LiveHost)
        self.host.lock=Lock()
        self.host.pending=self.host.producer=self.host.stamp=self.host.display=None
        self.host.spawn=Mock(side_effect=lambda args:Mock(stdout=io.BytesIO(b'frame'),stdin=io.BytesIO() if '--wait-layout' in args else None,poll=lambda:None))
        self.target=dict(pid=1,window=2,stamp='current')
        self.request=dict(profile='lan',quality='auto',stamp='current',originalUI=True,heartbeat=True,adaptive=True)
        self.http=Mock(wfile=io.BytesIO())
        self.host.prepare(self.target,self.request)
        self.pending=self.host.pending[2]

    def test_failed_prepared_encoder_falls_back_temporarily(self):
        from unittest.mock import patch
        self.pending.poll=lambda:9
        with patch('live_host.time.monotonic',return_value=100):
            self.host.serve(self.http,self.request,lambda:self.target)
            self.assertIn('--software',self.host.spawn.call_args.args[0])
        with patch('live_host.time.monotonic',return_value=161):
            self.assertNotIn('--software',self.host.stream_args(self.target,self.request))

    def test_adopt_exact_stream(self):
        self.host.serve(self.http,self.request,lambda:self.target)
        self.assertEqual(self.host.spawn.call_count,1)
        self.assertEqual(self.http.wfile.getvalue(),b'frame')
        self.assertIsNone(self.host.pending)
        self.assertTrue(self.pending.stdout.closed)

    def test_authorization_and_geometry_still_required(self):
        for stale in [None,dict(self.target,stamp='changed')]:
            self.host.serve(self.http,self.request,lambda:stale)
            self.http.reply.assert_called_with({},409)
            self.assertEqual(self.http.wfile.getvalue(),b'')
        self.host.observe(dict(self.target,stamp='changed'))
        self.pending.kill.assert_called_once()
        self.assertIsNone(self.host.pending)

    def test_stream_grace_is_bounded_and_ends_on_disconnect(self):
        from unittest.mock import Mock
        self.http.wfile=Mock()
        for profile,grace in [('usb',6),('lan',6),('direct',18),('remote',18)]:
            h=self.host
            def check(*args):
                self.assertFalse(h.lease_expired(h.deadline+grace))
                self.assertTrue(h.lease_expired(h.deadline+grace+1))
            self.http.wfile.write.side_effect=check
            h.serve(self.http,dict(self.request,heartbeat=True,profile=profile),lambda:self.target)
            self.http.wfile.write.assert_called_once()
            self.http.wfile.write.reset_mock()
            self.assertTrue(h.lease_expired(h.deadline+1))

    def test_no_reuse_after_quality_change(self):
        self.host.serve(self.http,dict(self.request,quality='low'),lambda:self.target)
        self.pending.kill.assert_called_once()
        self.assertEqual(self.host.spawn.call_count,2)

    def test_no_reuse_after_expiry(self):
        args,_,p=self.host.pending
        self.host.pending=(args,0,p)
        self.host.serve(self.http,self.request,lambda:self.target)
        self.pending.kill.assert_called_once()
        self.assertEqual(self.host.spawn.call_count,2)

    def test_standby_has_no_window_and_is_not_a_producer(self):
        from unittest.mock import patch
        host=self.host
        host.end_video()
        host.idle=host.stamp=None
        with patch('live_host.sp.Popen') as spawn:
            host.standby()
            host.standby()
            self.assertEqual(spawn.call_count,1)
            self.assertEqual(spawn.call_args.args[0],['./display','--standby'])
            self.assertIsNone(host.producer)
            self.assertIsNone(host.display)
            spawn.return_value.poll.return_value=None
            before=host.expiry
            with patch('live_host.time.monotonic',return_value=before-1):
                host.renew_standby()
            self.assertEqual(host.expiry,before+17)
            host.close_idle()
            host.renew_standby()
            spawn.return_value.stdin.close.assert_called_once()
            self.assertIsNone(host.idle)
            host.stamp='live'
            host.standby()
            self.assertEqual(spawn.call_count,1)

    def test_process_waits_for_layout_and_reuses_matching_target(self):
        host=self.host
        with host.during_layout(self.target,self.request) as warm:
            args,child=warm
            self.assertEqual(host.spawn.call_args.args[0],args+['--wait-layout'])
            self.assertFalse(child.stdin.getvalue())
            host.prepare(self.target,self.request,warm)
            self.assertEqual(child.stdin.getvalue(),b'ready\n')
        self.assertIs(host.pending[2],child)
        child.kill.assert_not_called()
        host.serve(self.http,self.request,lambda:self.target)
        self.assertEqual(host.spawn.call_count,2)

    def test_abandoned_or_switched_layout_releases_helper(self):
        host=self.host
        with self.assertRaises(TimeoutError):
            with host.during_layout(self.target,self.request) as (_,child):
                raise TimeoutError()
        child.kill.assert_called_once()
        self.assertTrue(child.stdin.closed)
        with host.during_layout(self.target,self.request) as warm:
            host.prepare(dict(self.target,window=8),self.request,warm)
            self.assertFalse(warm[1].stdin.getvalue())
        warm[1].kill.assert_called_once()
        self.assertIsNot(host.pending[2],warm[1])
