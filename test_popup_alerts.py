import unittest
from unittest.mock import Mock,patch
from popup_alerts import PopupAlerts,presentation


class PopupTests(unittest.TestCase):
    def setUp(self):
        self.web=Mock()
        self.web.pair.active_digest.return_value='pair'
        self.web.read.return_value={'subscription':True,'popups':True}
        self.web.notify.return_value=200
        self.alerts=PopupAlerts(self.web)
        self.dialog=dict(id='test',source='Test',pid=7,window=19,
                         buttons=[dict(title='OK')],lines=['Continue?'])
        self.clock=patch('popup_alerts.time.monotonic',return_value=100)
        self.time=self.clock.start()
        self.addCleanup(self.clock.stop)

    def record(self,*items,visible=False):
        return self.alerts.observe(dict(dialogs=list(items)),'pair',visible)

    def send(self,now):
        self.time.return_value=now
        self.alerts.send()

    def test_foreground_and_background_dedup(self):
        first=self.record(self.dialog)[0]
        second=self.record(dict(self.dialog,event='other-process'),visible=True)[0]
        self.assertEqual(first,second)
        self.send(101)
        self.web.notify.assert_not_called()
        self.assertEqual(self.alerts.target(first['route'])['window'],19)
        self.assertNotIn('Continue?',str(self.alerts.target(first['route'])))

    def test_two_windows_and_expiry(self):
        first,second=self.record(self.dialog,dict(self.dialog,window=22,system=True))
        self.assertNotEqual(first['route'],second['route'])
        for i in (101,102,103,105):self.send(i)
        self.assertEqual(self.web.notify.call_count,2)
        self.assertTrue(self.alerts.target(second['route'])['system'])
        self.send(701)
        self.assertFalse(self.alerts.target(first['route']))

    def test_retry_and_revocation(self):
        self.web.notify.side_effect=[503,200]
        first=self.record(self.dialog)[0]
        self.send(101)
        self.assertEqual(self.alerts.failure,503)
        self.send(106)
        self.record(self.dialog)
        self.send(111)
        self.assertEqual(self.alerts.failure,0)
        self.assertEqual(self.web.notify.call_count,2)
        self.record(dict(self.dialog,window=22))
        self.web.pair.active_digest.return_value='other'
        self.send(115)
        self.assertEqual(self.web.notify.call_count,2)
        self.assertFalse(self.alerts.target(first['route']))

    def test_filter_and_secure(self):
        self.assertIsNone(presentation(dict(self.dialog,lines=['a']*14)))
        self.assertIsNone(presentation(dict(self.dialog,buttons=[],lines=['表情'])))
        self.assertIsNone(presentation(dict(self.dialog,banner=True,lines=['掌桌提醒'])))
        self.assertNotIn('Continue?',str(presentation(dict(self.dialog,protected=True))))
        self.assertTrue(presentation(dict(self.dialog,system=True,banner=True,buttons=[])))

    def test_close_is_scoped_to_visible_system_notification(self):
        banner=dict(self.dialog,system=True,banner=True,closable=True,event="first")
        def take(event):return self.alerts.take_close(event["route"],"pair")
        self.assertIsNone(take(self.record(banner)[0]))
        old=self.record(banner,visible=True)[0]
        new=self.record(dict(banner,event="replacement"),visible=True)[0]
        self.assertIsNone(take(old))
        self.assertIsNone(self.alerts.take_close(new["route"],"other"))
        self.assertEqual(take(new),"replacement")
        self.assertIsNone(take(new))
        for extra in [dict(protected=True),dict(system=False),dict(closable=False)]:
            self.assertIsNone(take(self.record(dict(banner,**extra),visible=True)[0]))
        expiring=self.record(banner,visible=True)[0]
        self.time.return_value+=7
        self.assertIsNone(take(expiring))

    def test_important_dialog_beats_banner_and_pushes_once(self):
        banner=dict(self.dialog,system=True,banner=True,window=20)
        sheet=dict(self.dialog,alert=True)
        first,second=self.record(banner,sheet,visible=True)
        self.assertTrue(first['important'])
        self.assertFalse(second['important'])
        self.send(100.2)
        self.record(sheet)
        self.record(sheet,visible=True)
        self.send(104)
        self.web.notify.assert_called_once()
        self.assertEqual(self.web.notify.call_args.args[2],first['route'])
        self.assertEqual(self.web.notify.call_args.args[1]['state'],'需要处理')

    def test_queued_banner_keeps_legacy_delivery_after_modal(self):
        banner=dict(self.dialog,system=True,banner=True,window=20)
        modal=dict(self.dialog,modal=True)
        first,second=self.record(banner,modal)
        self.send(101)
        self.send(103)
        self.assertEqual([c.args[2] for c in self.web.notify.call_args_list],[first['route'],second['route']])

    def test_fixtures_never_surface_or_push(self):
        for app in ['test.palm.text','test.palm.watch','test.palm.other']:
            self.assertEqual(self.record(dict(self.dialog,id=app,modal=True)),[])
        self.send(105)
        self.web.notify.assert_not_called()

    def test_off(self):
        self.record(self.dialog)
        self.web.read.return_value={'subscription':True,'popups':False}
        self.send(101)
        self.web.notify.assert_not_called()

class SystemPromptTests(unittest.TestCase):
    def test_recording_permission_opens_desktop_without_exposing_text(self):
        row=presentation(dict(id='com.apple.UserNotificationCenter',pid=8,window=0,protected=True,
            title='录屏',lines=['private app name'],buttons=[dict(title='打开系统设置'),dict(title='拒绝')]))
        self.assertTrue(row['important'] and row['system'] and row['protected'])
        self.assertIn('高清桌面',row['summary'])
        self.assertNotIn('private',str(row))

    def test_ignore_file_picker_but_keep_confirmation(self):
        panel=dict(id='com.apple.appkit.xpc.openAndSavePanelService',pid=7,window=44,alert=True,
                   buttons=[dict(title='打开'),dict(title='取消')],lines=['位置','下载'])
        self.assertIsNone(presentation(panel))
        panel['buttons'][0]['title']='替换'
        self.assertTrue(presentation(panel)['important'])
