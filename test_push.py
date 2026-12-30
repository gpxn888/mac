import json
import tempfile
import unittest
from pathlib import Path
from ios_pair import IOSPair
from ios_push import Push, update, payload

class PushTests(unittest.TestCase):
    def test_independent_rotations_expiry_and_dialog_priority(self):
        from unittest.mock import Mock,patch
        p=object.__new__(Push)
        p.pair=Mock()
        p.pair.active_digest.return_value='key'
        targets=[dict(self.target,window=i) for i in range(1,9)]
        p.entries=tuple((500,'key',t,['',''],'app',str(t['window'])) for t in targets)
        p.samples={('key',str(t['window'])):(t,100,dict(t,state='done')) for t in targets}
        with patch('ios_push.time.monotonic',return_value=101):
            result=dict(states=[dict(targets[0],state='question')],dialogs=[dict(targets[7],event='real')])
            p.merge_samples(result,targets,'key')
            self.assertEqual(len(result['states']),8)
            self.assertEqual(result['states'][0]['state'],'question')
            self.assertEqual(result['states'][-1]['state'],'approval')
            self.assertEqual(result['states'][-1]['promptID'],'real')
            self.assertFalse(p.recent(targets,'old'))
            self.assertFalse(p.recent([dict(targets[0],pid=87)],'key'))
        with patch('ios_push.time.monotonic',return_value=105):
            self.assertFalse(p.recent(targets,'key'))
        self.assertEqual(update(dict(states=[dict(self.target,resolved=True,state='idle')]),self.target,'busy')[0],'idle')

    def test_opt_in_hook_is_scoped_and_does_not_copy_text(self):
        from unittest.mock import Mock
        import time,threading
        from watch_hook import signal
        p=object.__new__(Push)
        p.pair=Mock()
        p.pair.active_digest.return_value='key'
        p.lock=threading.Lock()
        p.hooks={}
        p.current=(time.monotonic()+500,'key',self.target,['',''],'app','route')
        data=dict(session_id='private',hook_event_name='PermissionRequest',tool_input='private')
        self.assertIsNone(signal(data,''))
        self.assertFalse(p.hook(signal(data,'9:8')))
        sent=signal(data,'9:7')
        self.assertNotIn('private',str(sent))
        self.assertTrue(p.hook(sent))
        self.assertFalse(p.hook(signal(dict(data,session_id='another'),'9:7')))
        scan={}
        p.apply_hooks(scan,p.entries)
        self.assertEqual(scan['states'][0]['state'],'approval')
        self.assertTrue(p.hook(signal(dict(data,hook_event_name='Stop',last_assistant_message='请告诉我选项？'),'9:7')))
        scan={}
        p.apply_hooks(scan,p.entries)
        self.assertEqual(scan['states'][0]['state'],'question')
        self.assertTrue(p.hook(signal(dict(data,hook_event_name='Stop'),'9:7')))
        p.apply_hooks(scan,p.entries)
        self.assertEqual(scan['states'][0]['state'],'question')
        scan={}
        p.apply_hooks(scan,p.entries)
        self.assertEqual(scan['states'][0]['state'],'done')
        self.assertNotIn('private',str(scan))

    def test_capture_failure_is_not_an_approval(self):
        for extra in [dict(state="permission"),dict(state="approval",promptID="screen-permission")]:
            scan={"states":[dict(self.target,**extra)]}
            self.assertFalse(update(scan,self.target,"busy")[1]["pending"])
            scan["dialogs"]=[dict(self.target,title="Confirm")]
            self.assertTrue(update(scan,self.target,"busy")[1]["pending"])

    target=dict(id='test.window',window=7,pid=9)

    def test_cage_completion_survives_unrelated_system_notice(self):
        row=dict(self.target,state="done",terminal=True,preview="终端任务已完成")
        kind,content=update(dict(states=[row],dialogs=[dict(system=True,lines=["unrelated"])]),self.target,"busy")
        self.assertEqual(kind,"done")
        self.assertEqual(content["preview"],"终端任务已完成")
        self.assertTrue(content["pending"])
        self.assertFalse(update(dict(states=[dict(row,state="idle")]),self.target,"busy")[1]["pending"])

    def test_terminal_push_dedup_retry_and_route(self):
        from unittest.mock import Mock,patch
        target=dict(self.target,id='io.github.lee-xeo.claude-cage')
        p=object.__new__(Push)
        p.current=(1000,'pair',target,['web',''],'Cage','route')
        p.samples={}
        p.pair=Mock()
        p.pair.active_digest.return_value='pair'
        p.popups=Mock()
        p.popups.enabled.return_value=True
        p.web=Mock()
        p.web.notify.side_effect=[503,200,200]
        p.stop=Mock()
        seq=['busy','done','done','unknown','done','busy','done','done']
        def event(state):
            return dict(states=[dict(target,terminal=True,state=state,completion='same',preview='终端状态')])
        p.call=Mock(side_effect=map(event,seq))
        clock=[0]
        def tick(seconds):
            clock[0]+=2  # Simulated observation times, independent of scanner cadence.
            return clock[0]>len(seq)*2
        p.stop.wait.side_effect=tick
        with patch("ios_push.time.monotonic",side_effect=lambda:clock[0]):
            p.run()
        self.assertEqual(p.web.notify.call_count,3)
        self.assertTrue(all(c.args[1]['state']=='已完成' and c.args[2]=='route'
                            for c in p.web.notify.call_args_list))
        self.assertEqual(p.failure,0)

    def test_file_panel_cannot_trigger_followed_approval(self):
        for label in ('另存为…','打开','Save As...','Open'):
            dialog=dict(self.target,buttons=[dict(title=label),dict(title='Cancel')],event='panel',
                        lines=['sample.txt'],modal=True)
            state=dict(self.target,state='approval',promptID='panel')
            self.assertFalse(update(dict(dialogs=[dialog],states=[state]),self.target,'busy')[1]['pending'])
            state.update(state='question',promptID='task')
            self.assertEqual(update(dict(dialogs=[dialog],states=[state]),self.target,'busy')[0],'question')
            dialog['buttons'].append(dict(title='Replace'))
            self.assertEqual(update(dict(dialogs=[dialog]),self.target,'')[0],'approval')

    def test_activity_first_no_web_duplicate_or_completion_delay(self):
        from ios_push import Delivery
        from unittest.mock import Mock
        push=Mock()
        push.pair.active_digest.return_value='owner'
        push.call.return_value=200
        item=(900,'owner',self.target,['web','live'],'Example','route')
        push.entries=(item,)
        slot=Delivery()
        for kind in ('busy','approval','question','done','done'):
            signal=dict(self.target,state=kind,preview='private')
            slot.step(push,item,dict(states=[signal]),signal)
        self.assertEqual(push.call.call_count,4)
        push.web.notify.assert_not_called()
        messages=[json.loads(c.args[2]['payload'])['aps'] for c in push.call.call_args_list]
        self.assertNotIn('alert',messages[0])
        for message in messages[1:]:
            self.assertNotIn('private',str(message['alert']))
            self.assertGreater(message['relevance-score'],messages[0]['relevance-score'])

    def test_old_web_binding_is_silent_without_losing_subscription(self):
        from unittest.mock import patch
        with tempfile.TemporaryDirectory() as tmp,patch('web_push.invoke') as send:
            base=Path(tmp)
            pair=IOSPair(base,'pin')
            grant=pair.issue()
            push=Push(base,pair)
            push.close()
            push.web.write(dict(owner=pair.active_digest(),subscription=True,popups=True,public='key'))
            q=dict(grant=grant,localActivity=True,target=self.target)
            self.assertFalse(push.configure(q)['web'])
            self.assertFalse(push.popups.enabled())
            self.assertEqual(push.web.notify('test',{}),410)
            self.assertTrue(push.web.configure(dict(grant=grant,action='enabled',enabled=True))['bound'])
            self.assertTrue(push.configure(q)['web'])
            self.assertTrue(push.popups.enabled())
            send.assert_not_called()

    def test_notification(self):
        original="确认？\nKeep UPPer Case"
        dialog=dict(pid=9,lines=original.splitlines())
        kind, content=update({'dialogs':[dialog]},self.target,'')
        self.assertEqual(kind,'approval')
        self.assertEqual(content['preview'],original)
        live=payload(content,True,'Example')['aps']
        self.assertTrue(live['content-state']['pending'])
        self.assertEqual(live['event'],'update')
        self.assertEqual(payload(content,False,'Example')['aps']['alert']['body'],original)
        self.assertFalse(update({'dialogs':[dict(dialog,pid=10)]},self.target,'')[1]['pending'])

    def test_completion(self):
        state=dict(self.target,state='idle',preview='完成')
        self.assertEqual(update({'states':[state]},self.target,'busy')[0],'done')
        self.assertEqual(update({'states':[state]},self.target,'')[0],'idle')

    def test_registration(self):
        with tempfile.TemporaryDirectory() as tmp:
            base=Path(tmp)
            pair=IOSPair(base,'pin')
            p=Push(base,pair)
            try:
                grant=pair.issue()
                q=dict(grant=grant,device='0'*64,target=self.target,bundle='example.app',
                       route='01234567-1234-4321-ABCD-0123456789ab')
                self.assertIn('error',p.configure(q))
                (base/'apns.json').write_text(json.dumps(dict(bundle=q['bundle'])))
                (base/'apns.p8').touch()
                for invalid in (dict(grant=''),dict(bundle='other'),dict(device='!'),
                                dict(route='file:///test'),dict(route=['test'])):
                    self.assertIn('error',p.configure({**q,**invalid}))
                self.assertTrue(p.configure(q)['ok'])
                self.assertEqual(p.current[-1],q['route'])
                self.assertTrue(p.configure(dict(off=True,grant=grant))['ok'])
                self.assertIsNone(p.current)
            finally:
                p.close()

    def test_many_windows_and_atomic_replacement(self):
        from uuid import uuid4
        from unittest.mock import Mock
        from ios_push import Delivery
        with tempfile.TemporaryDirectory() as tmp:
            pair=IOSPair(Path(tmp),'pin')
            p=Push(Path(tmp),pair)
            p.close()  # Drive delivery explicitly. No network or desktop access.
            p.web=Mock()
            p.web.read.return_value={'enabled':True,'subscription':True}
            p.web.notify.return_value=200
            grant=pair.issue()
            rows=[dict(target=dict(self.target,window=i),route=str(uuid4())) for i in range(1,33)]
            def register(group):
                return p.configure(dict(grant=grant,watches=group))
            self.assertEqual(register(rows)['count'],32)
            original=p.entries
            self.assertIn('error',p.configure(dict(grant=grant,watches=rows[:2],onePerApp=True)))
            self.assertIs(original,p.entries)
            other=dict(rows[1],target=dict(rows[1]['target'],id='other.app'))
            self.assertEqual(p.configure(dict(grant=grant,watches=[rows[0],other],onePerApp=True))['count'],2)
            self.assertEqual(register(rows[:3])['count'],3)
            saved=p.entries
            self.assertIn('error',register([]))
            self.assertIn('error',register([rows[0],rows[0]]))
            self.assertIs(saved,p.entries)
            slots=[Delivery() for _ in saved]
            def tick(*kinds):
                states=[dict(item[2],state=k,preview=k) for item,k in zip(saved,kinds)]
                for slot,item,signal in zip(slots,saved,states):
                    slot.step(p,item,dict(states=states),signal)
            for _ in range(2):
                tick('approval','busy','question')
            tick('busy','idle','question')
            tick('idle','idle','busy')
            self.assertEqual([c.args[2] for c in p.web.notify.call_args_list],
                             [rows[i]['route'] for i in [0,2,1,0]])
            self.assertEqual(register([rows[0],rows[2]])['count'],2)
            self.assertEqual([e[2]['window'] for e in p.entries],[1,3])

    def test_web_enrollment(self):
        from unittest.mock import patch
        with tempfile.TemporaryDirectory() as tmp,patch('web_push.invoke') as call:
            pair=IOSPair(Path(tmp),'pin')
            p=Push(Path(tmp),pair)
            try:
                q=dict(grant=pair.issue(),action='status')
                call.return_value=dict(private='secret',public='public')
                status=p.web.configure(q)
                self.assertNotIn('secret',str(status))
                self.assertFalse(status['bound'])
                self.assertEqual(p.web.path.stat().st_mode & 0o777,0o600)
                q.update(action='bind',data=json.dumps(dict(key='public',subscription={'test':1})))
                call.return_value=503
                self.assertIn('error',p.web.configure(q))
                self.assertFalse(p.web.read().get('subscription'))
                call.return_value=201
                response=p.web.configure(q)
                self.assertTrue(response['bound'])
                self.assertTrue(response['popups'])
                self.assertEqual(p.web.notify('private',dict(state='有新弹窗',preview='private-text'),
                                              popup_owner=pair.active_digest()),200)
                self.assertNotIn('private-text',str(call.call_args))
                self.assertIn('轻点查看 Mac 上的提示',str(call.call_args))
                response=p.web.configure(dict(grant=q['grant'],action='popups',popups=False))
                self.assertTrue(response['bound'])
                self.assertFalse(response['popups'])
                self.assertEqual(p.web.notify('test',{},popup_owner=pair.active_digest()),410)
                self.assertTrue(p.configure(dict(grant=q['grant'],target=self.target))['web'])
                self.assertFalse(p.configure(dict(grant=q['grant'],target=self.target))['live'])
                self.assertEqual(p.current[3],['web',''])
                (Path(tmp)/'apns.p8').touch()
                (Path(tmp)/'apns.json').write_text(json.dumps(dict(bundle='example.app')))
                both=dict(grant=q['grant'],target=self.target,bundle='example.app',activity='a'*64)
                self.assertTrue(p.configure(both)['web'])
                self.assertTrue(p.configure(both)['live'])
                self.assertEqual(p.current[3],['web','a'*64])
                self.assertTrue(p.configure(dict(both,bundle='other'))['web'])
                self.assertEqual(p.current[3],['web',''])
                route='01234567-1234-4321-ABCD-0123456789ab'
                self.assertEqual(p.web.notify('private-name',dict(state='等待确认',preview='private-text'),route),200)
                self.assertEqual(call.call_args[0][1]['route'],route)
                self.assertNotIn('private-text',str(call.call_args))
                self.assertNotIn('private-name',str(call.call_args))
                pair.revoke()
                self.assertEqual(p.web.notify('a',{}),410)
                self.assertIn('error',p.web.configure(q))
            finally:
                p.close()

    def test_slow_window_never_blocks_others_and_discards_obsolete_status(self):
        from concurrent.futures import ThreadPoolExecutor
        from threading import Event
        from unittest.mock import Mock
        from ios_push import Delivery
        push=Mock(stop=Event())
        push.pair.active_digest.return_value='pair'
        items=[(float('inf'),'pair',dict(self.target,window=n),['web',''],'App',str(n)) for n in (1,2)]
        push.entries=items
        started,release,second=Event(),Event(),Event()
        sent=[]
        def notify(name,content,route):
            sent.append((route,content['state']))
            if route=='1' and len(sent)==1:
                started.set()
                release.wait(3)
            if route=='2':second.set()
            return 200
        push.web.notify.side_effect=notify
        slots=[Delivery(),Delivery()]
        def queue(i,kind):
            row=dict(items[i][2],state=kind)
            slots[i].enqueue(pool,push,items[i],dict(states=[row]),row)
        with ThreadPoolExecutor(max_workers=2) as pool:
            try:
                queue(0,'approval')
                self.assertTrue(started.wait(1))
                queue(0,'question')
                queue(0,'done')
                queue(1,'question')
                self.assertTrue(second.wait(1))
            finally:release.set()
        self.assertEqual(sent,[('1','等待确认'),('2','需要回答'),('1','已完成')])

    def test_slow_live_failure_skips_obsolete_fallback(self):
        from threading import Event
        from unittest.mock import Mock
        from ios_push import Delivery
        item=(float('inf'),'pair',self.target,['web','live'],'App','1')
        push=Mock(stop=Event(),entries=[item])
        push.pair.active_digest.return_value='pair'
        slot=Delivery()
        def queue(kind):
            row=dict(self.target,state=kind)
            slot.enqueue(Mock(),push,item,dict(states=[row]),row)
        def fail(*args):
            queue('done')
            return 503
        push.call.side_effect=fail
        push.web.notify.return_value=200
        queue('approval')
        slot.drain(push)
        push.web.notify.assert_called_once()
        self.assertEqual(push.web.notify.call_args.args[1]['state'],'已完成')

    def test_no_delivery_after_unfollow(self):
        from threading import Event
        from unittest.mock import Mock
        from ios_push import Delivery
        push=Mock(stop=Event(),entries=[])
        slot=Delivery()
        item=(float('inf'),'pair',self.target,['web',''],'App','1')
        row=dict(self.target,state='done')
        slot.enqueue(Mock(),push,item,dict(states=[row]),row)
        slot.drain(push)
        push.web.notify.assert_not_called()
