import base64
import hashlib
from pathlib import Path
import tempfile
import unittest

from transfers import Inbox, CHUNK, FILE_LIMIT, CLIP_LIMIT


class TransferTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name) / '掌桌接收'
        self.box = Inbox(self.root)
        self.addCleanup(self.box.reset)

    def call(self, cmd, **kw):
        return self.box.run(dict(cmd=cmd, **kw), lambda row: row)

    def begin(self, data, name='测试.bin', kind='file'):
        return self.call('transferBegin', name=name, size=len(data), kind=kind)['transfer']

    def chunk(self, key, data, offset=0):
        return self.call('transferChunk', transfer=key, offset=offset,
                         data=base64.b64encode(data).decode())

    def finish(self, key, data):
        return self.call('transferFinish', transfer=key, sha256=hashlib.sha256(data).hexdigest())

    def test_chunks_and_no_overwrite(self):
        data = bytes(range(256)) * 1100
        key = self.begin(data)
        for start in range(0,len(data),CHUNK):
            part = data[start:start+CHUNK]
            self.assertEqual(self.chunk(key,part,start), {'offset':start+len(part)})
        self.assertFalse((self.root/'测试.bin').exists())
        self.assertEqual(self.finish(key,data)['name'],'测试.bin')
        empty = self.begin(b'')
        self.assertEqual(self.finish(empty,b'')['name'],'测试 (2).bin')
        self.assertEqual((self.root/'测试.bin').read_bytes(),data)
        self.assertEqual((self.root/'测试 (2).bin').read_bytes(),b'')
        self.assertEqual(len(list(self.root.iterdir())),2)
        self.assertEqual(self.call('clipboardFile',transfer=key,path='/tmp/other'),
                         dict(cmd='macClipboardFile',path=str(self.root/'测试.bin')))
        (self.root/'测试 (2).bin').replace(self.root/'测试.bin')
        self.assertIn('error',self.call('clipboardFile',transfer=key))
        self.box.reset()
        self.assertIn('error',self.call('clipboardFile',transfer=empty))

    def test_batch_order_and_all_or_nothing(self):
        keys=[]
        for i in range(23):
            key=self.begin(b'',name=f'file{i}.bin')
            self.finish(key,b'')
            keys.append(key)
        result=self.call('clipboardFiles',transfers=keys[::-1],paths=['/tmp/not-mine'])
        self.assertEqual(result['cmd'],'macClipboardFiles')
        self.assertEqual(result['paths'],[str(self.root/f'file{i}.bin') for i in reversed(range(len(keys)))])
        for bad in ([],keys[0],[keys[0]]*2,[None],keys+['absent'],[{}]):
            self.assertIn('error',self.call('clipboardFiles',transfers=bad))
        (self.root/'file4.bin').unlink()
        self.assertIn('error',self.call('clipboardFiles',transfers=keys))

    def test_validation(self):
        for name in ['../x','foo/bar','/a','a\\b','a:b','..','.hidden','a\n.txt','a\u202etxt','x'*221]:
            self.assertIn('error',self.call('transferBegin',kind='file',name=name,size=1))
        for kind, size in [('file',FILE_LIMIT+1),('text',CLIP_LIMIT+1),('image',-1),('file',True)]:
            self.assertIn('error',self.call('transferBegin',kind=kind,name='a',size=size))
        self.assertFalse(self.root.exists())

    def test_partial_and_expiry(self):
        key = self.begin(b'abc')
        self.assertIn('error',self.chunk(key,b'a',1))
        self.assertIn('error',self.chunk(key,b'overrun'))
        self.chunk(key,b'abc')
        self.assertIn('error',self.finish(key,b'def'))
        key = self.begin(b'abc')
        self.assertIn('error',self.finish(key,b''))
        key = self.begin(b'abc')
        self.chunk(key,b'a')
        self.assertTrue(self.call('transferCancel',transfer=key)['ok'])
        key = self.begin(b'abc')
        self.box.active['expires'] = 0
        self.assertIn('error',self.chunk(key,b'a'))
        self.assertFalse(list(self.root.iterdir()))

    def test_clipboard(self):
        self.assertEqual(self.call('clipboardRead'),dict(cmd='macClipboardRead'))
        for kind in ['text','image']:
            data = b'x' * (CHUNK+1)
            key = self.begin(data,kind=kind)
            self.assertIn('error',self.chunk(key,data))
            self.chunk(key,data[:CHUNK])
            self.chunk(key,data[CHUNK:],CHUNK)
            result = self.finish(key,data)
            self.assertEqual(result['cmd'],'macClipboardWrite')
            self.assertEqual(result['kind'],kind)
            self.assertEqual(base64.b64decode(result['data']),data)
        self.assertFalse(self.root.exists())

    def test_download_permission_fallback(self):
        from unittest.mock import patch
        fallback=self.root.parent/'private'/'掌桌接收'
        box=self.box=Inbox(self.root,fallback)
        self.addCleanup(box.reset)
        self.root.mkdir()
        (self.root/'测试.bin').write_bytes(b'first')
        create=tempfile.NamedTemporaryFile
        def restricted(**kw):
            if kw['dir']==self.root:raise PermissionError()
            return create(**kw)
        with patch('tempfile.NamedTemporaryFile',side_effect=restricted):
            key=self.begin(b'other')
            self.chunk(key,b'other')
            self.assertTrue(self.finish(key,b'other')['alternate'])
        self.assertEqual(self.call('clipboardFile',transfer=key)['path'],str(fallback/'测试.bin'))
        rows=self.call('inboxList')['files']
        self.assertEqual(len(rows),2)
        for row in rows:
            data=self.call('inboxRead',name=row['name'],id=row['id'],offset=0)
            self.assertEqual(base64.b64decode(data['data']),b'other' if row['alternate'] else b'first')
        with patch('os.open',side_effect=PermissionError()):
            self.assertTrue(self.call('inboxList')['restricted'])

    def test_write_failures(self):
        import errno
        from unittest.mock import patch
        for code,msg in [(errno.ENOSPC,'空间不足'),(errno.EACCES,'文件与文件夹'),(errno.EROFS,'只读')]:
            with patch('tempfile.NamedTemporaryFile',side_effect=OSError(code,'test')):
                self.assertIn(msg,self.call('transferBegin',name='a',kind='file',size=1)['error'])

    def test_blocked_disk_does_not_block_session_rotation(self):
        from threading import Event,Thread
        from unittest.mock import patch
        from transfers import TransferGate
        gate=TransferGate(self.box)
        generation=gate.generation
        entered,release=Event(),Event()
        key=self.begin(b'')
        q=dict(cmd='transferFinish',transfer=key,sha256=hashlib.sha256(b'').hexdigest())
        def slow(*args):
            entered.set()
            release.wait(3)
            raise PermissionError()
        with patch('transfers.publish',side_effect=slow):
            t=Thread(target=gate.run,args=(generation,q,None))
            t.start()
            try:
                self.assertTrue(entered.wait(1))
                gate.invalidate()
                gate.expire()
                self.assertIn('正在处理',gate.run(gate.generation,dict(cmd='inboxList'),None)['error'])
                self.assertTrue(t.is_alive())
            finally:
                release.set()
                t.join(2)
        self.assertIn('连接已切换',gate.run(generation,q,None)['error'])
        self.assertEqual(gate.run(gate.generation,dict(cmd='inboxList'),None)['files'],[])
