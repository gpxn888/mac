import json
import tempfile
import unittest
from pathlib import Path
from ios_pair import IOSPair
from ios_push import Push, update, payload

class PushTests(unittest.TestCase):
    target=dict(id='test.window',window=7,pid=9)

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
                q=dict(grant=grant,device='0'*64,target=self.target,bundle='example.app')
                self.assertIn('error',p.configure(q))
                (base/'apns.json').write_text(json.dumps(dict(bundle=q['bundle'])))
                (base/'apns.p8').touch()
                for invalid in (dict(grant=''),dict(bundle='other'),dict(device='!')):
                    self.assertIn('error',p.configure({**q,**invalid}))
                self.assertTrue(p.configure(q)['ok'])
                self.assertTrue(p.configure(dict(off=True,grant=grant))['ok'])
                self.assertIsNone(p.current)
            finally:
                p.close()
