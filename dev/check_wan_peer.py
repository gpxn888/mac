"""Optional echo-only Mac ↔ Linux VPS ICE test. No desktop/session data."""
import gzip, hashlib, json, os, platform, select, shlex, socket, subprocess as sp, sys, tempfile
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from peer_link import Peer

remote = r'''
import os, tempfile, gzip, hashlib, sys, json, socket, time, subprocess as sp, signal, select
def deadline(*args): raise TimeoutError()
signal.signal(signal.SIGALRM,deadline)
with tempfile.TemporaryDirectory(prefix='palm-test-') as tmp:
    signal.alarm(90)
    exe=tmp+'/peer'
    data=gzip.decompress(sys.stdin.buffer.read(SIZE))
    assert hashlib.sha256(data).hexdigest()==DIGEST
    with open(exe,'wb') as f:f.write(data)
    os.chmod(exe,0o700)
    p=sp.Popen([exe],stdin=sp.PIPE,stdout=sp.PIPE,stderr=sp.DEVNULL)
    try:
        p.stdin.write(b'{}\n');p.stdin.flush()
        sys.stdout.buffer.write(p.stdout.readline());sys.stdout.flush()
        p.stdin.write(sys.stdin.buffer.readline());p.stdin.flush()
        port=json.loads(p.stdout.readline())
        with socket.create_connection(('127.0.0.1',port),timeout=8) as s:
            times=[]
            for i in range(7):
                msg=os.urandom(32)
                t=time.monotonic()
                s.sendall(msg)
                assert s.recv(32,socket.MSG_WAITALL)==msg
                times.append(round((time.monotonic()-t)*1000))
            print(json.dumps(times),flush=True)
    finally:
        p.terminate();p.wait()
'''
if __name__=='__main__':
    arch=sys.argv[1]
    assert arch in ('amd64','arm64')
    target=(Path.home()/'.local/share/palmdesk/relay-host').read_text().strip()
    with tempfile.TemporaryDirectory() as tmp, socket.socket() as listener:
        exe=Path(tmp)/'peer'
        sp.run(['go','build','-trimpath','-ldflags=-s -w','-o',exe,'.'],cwd='peer',
               env=dict(os.environ,GOOS='linux',GOARCH=arch,CGO_ENABLED='0'),check=True)
        binary=exe.read_bytes()
        wire=gzip.compress(binary,compresslevel=2)
        code=remote.replace('SIZE',str(len(wire))).replace('DIGEST',repr(hashlib.sha256(binary).hexdigest()))
        listener.bind(('127.0.0.1',0));listener.listen();listener.settimeout(16)
        peer=Peer(target.split('@')[-1],listener.getsockname()[1])
        proc=sp.Popen(['ssh','-T','-oBatchMode=yes','-oStrictHostKeyChecking=yes','-oConnectTimeout=8',
                       '--',target,'python3 -c '+shlex.quote(code)],stdin=sp.PIPE,stdout=sp.PIPE,stderr=sp.DEVNULL)
        try:
            proc.stdin.write(wire);proc.stdin.flush()
            assert select.select([proc.stdout],[],[],30)[0]
            offer=json.loads(proc.stdout.readline())
            result=peer.answer(offer)
            proc.stdin.write(json.dumps(result['answer']).encode()+b'\n');proc.stdin.flush()
            print('ICE signalling completed',flush=True)
            with listener.accept()[0] as link:
                link.settimeout(10)
                for i in range(7):
                    payload=link.recv(32,socket.MSG_WAITALL)
                    assert len(payload)==32
                    link.sendall(payload)
            print('WebRTC echo RTT ms',json.loads(proc.stdout.readline()))
        finally:
            peer.stop()
            proc.stdin.close()
            print('test process exit',proc.wait(timeout=20))
