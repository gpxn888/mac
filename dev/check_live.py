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
    args=[path,'--text','--taps-only']
    if '--hd' in sys.argv or '--editing' in sys.argv:args.append('--input')
    if '--editing' in sys.argv:args.append('--editing')
    proc=sp.Popen(args,stdout=sp.PIPE,text=True)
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
        if '--adaptive' in sys.argv:
            for codec in [[],['--hevc']]:
                args=['./stream',str(d['pid']),str(d['window']),*map(str,PROFILES['remote']),'--adaptive',*codec]
                p=sp.Popen(args,stdin=sp.PIPE,stdout=sp.PIPE)
                try:
                    assert select.select([p.stdout],[],[],6)[0]
                    w,h=struct.unpack('>II',p.stdout.read(8))
                    assert h&65536
                    hevc=bool(w&65536)
                    assert not hevc or codec
                    def frame():
                        n,ts=struct.unpack('>IQ',p.stdout.read(12))
                        packet=p.stdout.read(n)
                        assert len(packet)==n and packet[:4]==bytes([0,0,0,1])
                        return ts,(packet[4]>>1)&63 if hevc else packet[4]&31
                    start,kind=frame()
                    assert kind==(32 if hevc else 7)
                    p.stdin.write(b'1400000\n')
                    p.stdin.flush()
                    while True:
                        assert select.select([p.stdout],[],[],4)[0]
                        ts,k=frame()
                        if k==kind and ts-start>340:break
                        assert ts-start<4000
                    print('adaptive idle keyframe', 'HEVC' if hevc else 'AVC', ts-start, 'ms')
                finally:
                    p.terminate();p.wait()
        def tap(stamp,x,y):return call('touch',id=bid,stamp=stamp,x=x,y=y,kind='tap')
        assert 'error' in tap('invalid',.5,.5)
        for x,y in [(.25,.25),(.5,.5),(.75,.75)]:
            # Only retry a pre-dispatch rejection. Never replay a delivered tap.
            for attempt in range(5):
                result=tap(state()['stamp'],x,y)
                if result.get('error')!='目标位置被其他窗口遮挡，请再试':break
                time.sleep(.2)
            assert not result,(x,y,result)
            assert select.select([proc.stdout],[],[],2)[0]
            vx,vy=map(int,proc.stdout.readline().split())
            assert abs(vx-d['width']*x)<3 and abs(vy-d['height']*y)<3,(x,y,vx,vy)
        print('tap + stale guard OK',flush=True)
        host.observe(d);assert host.move(d,dict(fitW=510,fitH=650,layout='local'))
        time.sleep(.7);assert (state()['width'],state()['height'])==(510,650),state()
        assert call('live',id=bid,dimensions=True)['writable']
        assert not host.move(dict(state(),window=-1),dict(fitW=800,fitH=400,layout='local'))
        for w,h in [(740,420),(440,780),(660,660)]:
            assert host.move(state(),dict(fitW=w,fitH=h,layout='local'))
            after=state()
            assert (after['width'],after['height'])==(w,h),after
            print('resized',w,h)

        host.deadline=0
        time.sleep(2.5)
        assert state()['stamp']==d['stamp']
        print('resize + expired lease restore OK')
        if '--editing' in sys.argv:
            def send(kind,expected=None,**params):
                reply=call('touch',id=bid,stamp=state()['stamp'],kind=kind,**params)
                assert not reply,(kind,reply.get('error'))
                if expected:
                    assert select.select([proc.stdout],[],[],2)[0],kind
                    event=proc.stdout.readline().strip()
                    assert event==expected,(kind,event)
            for dy,label in [(80,'positive'),(-80,'negative')]:
                send('scroll',label,x=.5,y=.5,dy=dy)
            send('right','right',x=.5,y=.5)
            send('tap',x=180/800,y=46/500)
            time.sleep(.2)
            send('paste','inserted',text='掌桌 Test')
            send('selectAll')
            time.sleep(.2)
            assert call('touch',id=bid,stamp=state()['stamp'],kind='copy').get('clipboard')=='掌桌 Test'
            send('arrowRight')
            time.sleep(.2)
            send('delete','deleted')
            print('Scroll both ways + right click + paste + copy + arrow + delete OK')
        if '--hd' in sys.argv:
            # Opt in only. The system placeholder display can disappear temporarily.
            for w,h in [(900,1239),(1440,699)]:
                with host.lock:
                    host.observe(state())
                    assert host.move(state(),dict(fitW=w,fitH=h,layout='virtual'))
                after=state()
                assert (after['width'],after['height'])==(w,h),after
                video=sp.Popen(['./stream',str(d['pid']),str(d['window']),*map(str,PROFILES['usb'])],stdout=sp.PIPE)
                try:
                    assert select.select([video.stdout],[],[],6)[0]
                    vw,vh,n=struct.unpack('>III',video.stdout.read(12))
                    assert (vw,vh)==(2*w,2*h) and n>4,(vw,vh,n)
                    assert video.stdout.read(n).startswith(bytes([0,0,0,1]))
                    print('HiDPI',vw,vh,flush=True)
                    if w==900:
                        assert not tap(after['stamp'],180/w,46/h)
                        time.sleep(.2)
                        for kind,text,expected in [('type','掌桌 Test','inserted'),('delete','','deleted')]:
                            result=call('touch',id=bid,stamp=after['stamp'],kind=kind,text=text)
                            assert not result,result
                            assert select.select([proc.stdout],[],[],2)[0],kind
                            event=proc.stdout.readline().strip()
                            assert event==expected,(kind,event)
                        print('HiDPI Unicode + delete OK',flush=True)
                finally:
                    video.terminate();video.wait()
            with host.lock:host.deadline=0
            for _ in range(60):
                time.sleep(.1)
                with host.lock:
                    if host.display is None:break
            assert host.display is None and state()['stamp']==d['stamp'],state()
            print('HiDPI expired lease restore OK')
    finally:
        host.stop()
        proc.terminate();proc.wait(timeout=5)
