"""Exercise a WebKit terminal's single-cell textarea without writing into a real shell."""
import plistlib, subprocess as sp, tempfile, time
from pathlib import Path
from window_check import call

with tempfile.TemporaryDirectory() as tmp:
    app=Path(tmp)/'AAPalmCaret.app/Contents'
    (app/'MacOS').mkdir(parents=True)
    bid='test.palm.caret'
    (app/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier=bid,CFBundleName='AAPalmCaret',CFBundleExecutable='AAPalmCaret',CFBundlePackageType='APPL')))
    src=Path(tmp)/'main.swift'
    src.write_text('''import Cocoa
import WebKit
let app=NSApplication.shared
app.setActivationPolicy(.regular)
let w=NSWindow(contentRect:NSRect(x:0,y:0,width:600,height:460),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
let web=WKWebView(frame:w.contentView!.bounds)
w.contentView=web
web.loadHTMLString("""
<body style="margin:0"><main style="height:420px" onclick="document.querySelector('textarea').focus()">
<textarea style="position:absolute;left:30px;top:300px;width:8px;height:18px;padding:0;border:0" oninput="document.title=this.value"></textarea></main>
""",baseURL:nil)
w.center();w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
Timer.scheduledTimer(withTimeInterval:0.1,repeats:true){_ in
 if web.title=="掌桌"{print("ok");fflush(stdout);exit(0)}
}
app.run()''')
    exe=app/'MacOS/AAPalmCaret'
    sp.run(['swiftc',src,'-o',exe],check=True)
    proc=sp.Popen([exe],stdout=sp.PIPE,text=True)
    try:
        time.sleep(2.5)
        assert proc.poll() is None,proc.returncode
        assert any(a['id']==bid for a in call('apps')['apps'])
        opened=call('open',id=bid,mirror=True)
        assert not opened.get('error'),opened.get('error')
        time.sleep(.8)
        d=call('live',id=bid)
        assert 'height' in d,d.get('error')
        def touch(kind,**kw):
            return call('touch',kind=kind,id=bid,stamp=d['stamp'],**kw)
        r=touch('tap',x=.5,y=1-151/d['height'],detectEditor=True)
        assert r.get('editable'),r.get('error')
        result=touch('type',focus=r['focus'],text='掌桌')
        assert not result.get('error'),result.get('error')
        assert proc.communicate(timeout=4)[0].strip()=='ok'
        print('WebKit caret tap and Chinese DOM input OK')
    finally:
        if proc.poll() is None:proc.terminate()
        proc.wait()
