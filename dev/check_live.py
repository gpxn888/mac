"""Local, disposable AppKit window. Verify streaming, input and geometry leases."""
from pathlib import Path
import plistlib, subprocess as sp, tempfile, time, select, struct, sys, threading
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from window_check import call
from live_host import LiveHost, PROFILES

with tempfile.TemporaryDirectory() as tmp:
    app=Path(tmp)/'PalmVideo.app/Contents'
    bid='test.palm.video'
    (app/'MacOS').mkdir(parents=True)
    (app/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier=bid,CFBundleExecutable='PalmVideo',CFBundlePackageType='APPL')))
    path=app/'MacOS/PalmVideo'
    src=Path(tmp)/'main.swift'
    src.write_text(Path('Mapping.swift').read_text().replace('[.borderless]','[.borderless,.resizable]'))
    sp.run(['swiftc',src,'-o',path],check=True)
    proc=sp.Popen([path,'--text'],stdout=sp.PIPE,text=True)
    host=LiveHost(threading.Lock())
    try:
        for _ in range(20):
            if any(a['id']==bid for a in call('apps')['apps']):break
            time.sleep(.25)
        call('open',id=bid,mirror=True)
        def state():return call('live',id=bid)
        d=state()
        assert d['pid']==proc.pid
        for name,profile in PROFILES.items():
            p=sp.Popen(['./stream',str(d['pid']),str(d['window']),*map(str,profile)],stdout=sp.PIPE)
            try:
                assert select.select([p.stdout],[],[],6)[0],name
                w,h,size=struct.unpack('>III',p.stdout.read(12))
                data=p.stdout.read(size)
                assert data[:4]==bytes([0,0,0,1]) and data[4]&31==7, data[:8]
                print(name,w,h,size,flush=True)
            finally:
                p.terminate();p.wait()
        def tap(stamp,x,y):return call('touch',id=bid,stamp=stamp,x=x,y=y,kind='tap')
        assert 'error' in tap('invalid',.5,.5)
        for x,y in [(.25,.25),(.5,.5),(.75,.75)]:
            assert not tap(state()['stamp'],x,y)
            assert select.select([proc.stdout],[],[],2)[0]
            vx,vy=map(int,proc.stdout.readline().split())
            assert abs(vx-d['width']*x)<3 and abs(vy-d['height']*y)<3
        print('tap + stale guard OK',flush=True)
        assert host.move(d,dict(fitW=510,fitH=650,layout='local'))
        assert state()['width']==510
        host.deadline=0
        time.sleep(2.5)
        assert state()['stamp']==d['stamp']
        print('resize + expired lease restore OK')
    finally:
        host.stop()
        proc.terminate();proc.wait(timeout=5)
