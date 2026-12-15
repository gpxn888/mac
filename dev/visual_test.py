"""Local OCR + coordinate round trip on a disposable, text-only custom view."""
from pathlib import Path
import plistlib, subprocess, tempfile, time, select
from window_check import call

with tempfile.TemporaryDirectory() as tmp:
    app=Path(tmp)/'PalmDrawn.app/Contents'
    bid='test.palm.drawn'
    (app/'MacOS').mkdir(parents=True)
    (app/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier=bid,CFBundleExecutable='PalmDrawn',CFBundlePackageType='APPL')))
    path=app/'MacOS/PalmDrawn'
    subprocess.run(['swiftc','Mapping.swift','-o',path],check=True)
    proc=subprocess.Popen([path,'--text'],stdout=subprocess.PIPE,text=True)
    try:
        time.sleep(.9)
        for _ in range(15):
            if any(a['id']==bid for a in call('apps')['apps']):break
            time.sleep(.2)
        view=call('open',id=bid)
        assert view.get('pid')==proc.pid,view.get('error')
        assert not any('PalmDesk Test' in r['label'] for r in view['rows'])
        def scan(**kw):return call('visual',id=bid,pid=proc.pid,**kw)
        assert 'error' in call('visual',id=bid,pid=proc.pid+1)
        assert 'error' in scan(visualKey='unknown')
        def read():
            d=scan()
            assert 'jpeg' not in d and 'lines' in d,d.get('error')
            return next(r['key'] for r in d['lines'] if r['text']=='PalmDesk Test')
        old=read();read()
        assert 'error' in scan(visualKey=old)
        current=read()
        result=scan(visualKey=current)
        assert 'error' not in result,result.get('error')
        assert select.select([proc.stdout],[],[],3)[0]
        x,y=map(int,proc.stdout.readline().split())
        assert 180<x<620 and 125<y<200
        assert 'error' in scan(visualKey=current)
        print('Custom drawing: OCR hit, stale reference and PID checks OK',x,y)
    finally:
        proc.terminate();proc.wait(timeout=4)
