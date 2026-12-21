"""iOS transfers. Call only after authenticating, outside the server's RPC lock."""
import base64
from contextlib import suppress
import errno
import hashlib
import os
from pathlib import Path
import secrets
import stat
import tempfile
import threading
import time
import unicodedata

COMMANDS={'inboxList','inboxRead','transferBegin','transferChunk','transferCancel','transferFinish','clipboardRead','clipboardFile','clipboardFiles'}
CHUNK=120*1024
FILE_LIMIT=512*1024*1024
CLIP_LIMIT=20*1024*1024

def filename(value):
    if not isinstance(value,str):raise ValueError()
    name=unicodedata.normalize('NFC',value).strip()
    if (not name or name.startswith('.') or len(name.encode())>220 or
        any(c in '/\\:' or unicodedata.category(c) in ('Cc','Cs') or
            unicodedata.bidirectional(c) in ('RLO','LRO','RLE','LRE','PDF') for c in name)):
        raise ValueError()
    return name

def publish(source,target):
    # Same-directory atomic publication. Never replace an existing user file.
    if os.uname().sysname=='Darwin':
        import ctypes
        rename=ctypes.CDLL(None,use_errno=True).renamex_np
        rename.argtypes=(ctypes.c_char_p,ctypes.c_char_p,ctypes.c_uint)
        rename.restype=ctypes.c_int
        if rename(os.fsencode(source),os.fsencode(target),4):  # RENAME_EXCL
            code=ctypes.get_errno()
            raise OSError(code,os.strerror(code))
        return True
    os.link(source,target,follow_symlinks=False)
    return False


class TransferGate:
    """Serialize file work without making session renewal wait for disk I/O."""
    def __init__(self,box):
        self.box=box
        self.lock=threading.Lock()
        self.generation=object()
        self.current=self.generation

    def invalidate(self):
        # Called under the control lock. Never acquire the file lock here.
        self.generation=object()

    def clean(self):
        generation=self.generation
        if self.current is not generation:
            self.box.reset()
            self.current=generation

    def expire(self):
        if not self.lock.acquire(False):return
        try:
            self.clean()
            self.box.expire()
        finally:self.lock.release()

    def run(self,generation,q,rpc):
        if not self.lock.acquire(timeout=0.5):
            return {'error':'Mac 正在处理另一项文件操作，请稍后重试'}
        try:
            self.clean()
            if generation is not self.generation:return {'error':'连接已切换，请重新选择文件'}
            return self.box.run(q,rpc)
        finally:self.lock.release()


class Inbox:
    def __init__(self,root,fallback=None):
        self.root=Path(root)
        self.roots=[self.root]+([Path(fallback)] if fallback else [])
        self.active=None
        self.files={}

    def cancel(self):
        item,self.active=self.active,None
        if not item:return
        with suppress(OSError):item['sink'].close()
        if item['part']:
            with suppress(OSError):item['part'].unlink(missing_ok=True)

    def expire(self):
        now=time.monotonic()
        if self.active and now>self.active['expires']:self.cancel()
        self.files={k:v for k,v in self.files.items() if now<v[3]}

    def reset(self):
        self.cancel()
        self.files.clear()

    def run(self,q,rpc):
        try:
            self.expire()
            return self.handle(q,rpc)
        except (ValueError,TypeError,KeyError,OverflowError):
            return {'error':'传送参数无效，请检查文件名或重新选择'}
        except OSError as e:
            if q['cmd'].startswith('transfer'):self.cancel()
            if e.errno in (errno.ENOSPC,errno.EDQUOT):return {'error':'Mac 可用空间不足，请腾出空间后重试'}
            if isinstance(e,PermissionError):return {'error':'Mac 拒绝访问，请在「隐私与安全性 → 文件与文件夹 → 掌桌」允许访问下载文件夹'}
            if e.errno==errno.EROFS:return {'error':'Mac 接收目录所在磁盘只读'}
            if q['cmd'].startswith('clipboard'):return {'error':'无法访问 Mac 剪贴板或已接收文件'}
            return {'error':'Mac 无法保存文件，请检查掌桌接收文件夹'}

    def create_part(self):
        for root in self.roots:
            try:
                root.mkdir(parents=True,mode=0o700,exist_ok=True)
                if root.is_symlink():raise ValueError()
                return tempfile.NamedTemporaryFile(dir=root,prefix='.palmdesk-',suffix='.part',delete=False)
            except PermissionError:
                if root==self.roots[-1]:raise

    def download(self,q):
        rows=[]
        denied=False
        listing=q['cmd']=='inboxList'
        for root in self.roots:
            try:
                result=self.read_root(q,root)
                if not listing:return result
                rows.extend(result)
            except FileNotFoundError:continue
            except PermissionError:denied=True
            except ValueError:
                if listing:raise
                # A file of the same name in the other directory may match.
                continue
        if listing:
            if denied and not rows and len(self.roots)==1:raise PermissionError()
            return dict(files=[x[2] for x in sorted(rows,key=lambda r:r[:2],reverse=True)[:100]],restricted=denied)
        return dict(error='文件已移动或更改，请刷新后重新选择')

    def read_root(self,q,root):
        # Restrict both listing and reading to single-link files under the inbox.
        def entry(name,st):
            if not stat.S_ISREG(st.st_mode) or st.st_nlink!=1 or st.st_size>FILE_LIMIT:raise ValueError()
            key=hashlib.sha256(repr((name,st.st_dev,st.st_ino,st.st_size,st.st_mtime_ns,st.st_ctime_ns)).encode()).hexdigest()
            return dict(name=name,id=key,size=st.st_size,alternate=root!=self.root)
        directory=os.open(root,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW)
        try:
            if q['cmd']=='inboxList':
                files=[]
                for name in os.listdir(directory):
                    try:
                        if filename(name)!=name:continue
                        st=os.stat(name,dir_fd=directory,follow_symlinks=False)
                        files.append((st.st_mtime_ns,name,entry(name,st)))
                    except (OSError,ValueError):continue
                return files
            name=filename(q['name'])
            offset=q['offset']
            if name in ('.','..') or '/' in name or name.startswith('.'):raise ValueError()
            fd=os.open(name,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK,dir_fd=directory)
            try:
                row=entry(name,os.fstat(fd))
                if type(offset)!=int or not 0<=offset<=row['size'] or row['id']!=q['id']:raise ValueError()
                data=os.pread(fd,CHUNK,offset)
                if row!=entry(name,os.fstat(fd)):raise ValueError()
                return dict(data=base64.b64encode(data).decode())
            finally:os.close(fd)
        finally:os.close(directory)

    def handle(self,q,rpc):
        cmd=q['cmd']
        if cmd in ('inboxList','inboxRead'):
            return self.download(q)
        if cmd=='clipboardRead':return rpc({'cmd':'macClipboardRead'})
        if cmd=='transferBegin':
            kind=q['kind']
            if kind not in ('file','text','image'):raise ValueError()
            name=filename(q['name']) if kind=='file' else ''
            size=q['size']
            if type(size)!=int or not 0<=size<=(FILE_LIMIT if name else CLIP_LIMIT):raise ValueError()
            self.cancel()
            part=None
            if name:
                sink=self.create_part()
                part=Path(sink.name)
            else:sink=tempfile.TemporaryFile()
            key=secrets.token_urlsafe(24)
            self.active=dict(id=key,kind=kind,name=name,size=size,offset=0,part=part,sink=sink,
                             digest=hashlib.sha256(),expires=time.monotonic()+120)
            return {'transfer':key}
        if cmd in ('clipboardFile','clipboardFiles'):
            keys=[q['transfer']] if cmd=='clipboardFile' else q['transfers']
            if not isinstance(keys,list) or not 1<=len(keys)<=512 or len(set(keys))!=len(keys):
                raise ValueError()
            paths=[]
            for key in keys:
                if not isinstance(key,str) or key not in self.files:
                    return {'error':'传送记录已过期，请在 Mac 接收文件夹中查看'}
                path,dev,ino,_=self.files[key]
                if path.parent not in self.roots or path.parent.is_symlink() or not path.is_file() or path.is_symlink():raise ValueError()
                st=path.stat()
                if (st.st_dev,st.st_ino)!=(dev,ino):return {'error':'文件已更换，请在 Mac 上确认'}
                paths.append(str(path))
            if cmd=='clipboardFile':return rpc({'cmd':'macClipboardFile','path':paths[0]})
            return rpc({'cmd':'macClipboardFiles','paths':paths})
        key=q['transfer']
        a=self.active
        if not a or key!=a['id']:return {'error':'传送已过期，请重新发送'}
        if cmd=='transferCancel':
            self.cancel()
            return {'ok':True}
        if cmd=='transferChunk':
            data=base64.b64decode(q['data'],validate=True)
            if (not 0<len(data)<=CHUNK or type(q['offset'])!=int or
                q['offset']!=a['offset'] or a['offset']+len(data)>a['size']):raise ValueError()
            a['sink'].write(data)
            a['digest'].update(data)
            a['offset']+=len(data)
            a['expires']=time.monotonic()+120
            return {'offset':a['offset']}
        if cmd!='transferFinish':raise ValueError()
        try:
            if a['offset']!=a['size'] or a['digest'].hexdigest()!=q['sha256']:
                return {'error':'完整性校验未通过，未保存，请重试'}
            if not a['name']:
                a['sink'].seek(0)
                return rpc(dict(cmd='macClipboardWrite',kind=a['kind'],
                                data=base64.b64encode(a['sink'].read()).decode('ascii')))
            a['sink'].flush()
            os.fsync(a['sink'].fileno())
            root=a['part'].parent
            if root not in self.roots or root.is_symlink():raise ValueError()
            st=os.fstat(a['sink'].fileno())
            if not os.path.samestat(a['part'].lstat(),st):raise ValueError()
            if hasattr(os,'setxattr') and os.uname().sysname=='Darwin':
                os.setxattr(a['part'],'com.apple.quarantine',f'0081;{int(time.time()):x};PalmDesk;'.encode())
            name=Path(a['name'])
            for i in range(10000):
                target=root/(name.name if not i else f'{name.stem} ({i+1}){name.suffix}')
                try:
                    if publish(a['part'],target):a['part']=None
                except FileExistsError:continue
                self.files[key]=(target,st.st_dev,st.st_ino,time.monotonic()+3600)
                if len(self.files)>512:del self.files[next(iter(self.files))]
                return {'ok':True,'name':target.name,'alternate':root!=self.root}
            return {'error':'同名文件太多，请换一个名称'}
        finally:self.cancel()
