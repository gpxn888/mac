import base64,os,tempfile,unittest
from pathlib import Path
from transfers import Inbox,CHUNK

class DownloadTests(unittest.TestCase):
    def test_restricted_chunks(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d)
            item=root/'file'
            item.write_bytes(b'x'*CHUNK+b'end')
            (root/'link').symlink_to(item)
            hidden=root/'.hidden'
            hidden.touch()
            os.link(hidden,root/'alias')
            box=Inbox(root)
            rows=box.run(dict(cmd='inboxList'),None)['files']
            self.assertEqual([r['name'] for r in rows],['file'])
            q=dict(rows[0],cmd='inboxRead',offset=CHUNK)
            self.assertEqual(base64.b64decode(box.run(q,None)['data']),b'end')
            for name in ['../file','link','alias','.hidden']:
                self.assertIn('error',box.run(dict(q,name=name),None))
            item.write_bytes(b'new')
            self.assertIn('error',box.run(dict(q,offset=0),None))
