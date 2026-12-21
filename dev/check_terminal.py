"""Exercise the actual asynchronous ScreenCaptureKit -> Vision -> state path."""
import json
from pathlib import Path
import plistlib
import subprocess as sp
import tempfile
import time

with tempfile.TemporaryDirectory() as temp:
    root=Path(temp)
    app=root/'PalmTerminal.app/Contents'
    bid='test.palm.terminal'
    (app/'MacOS').mkdir(parents=True)
    (app/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier=bid,
        CFBundleExecutable='PalmTerminal',CFBundlePackageType='APPL')))
    src=root/'main.swift'
    src.write_text(r'''
import Cocoa
let app=NSApplication.shared
app.setActivationPolicy(.regular)
let w=NSWindow(contentRect:NSRect(x:0,y:0,width:740,height:460),
    styleMask:[.titled,.closable],backing:.buffered,defer:false)
let label=NSTextField(wrappingLabelWithString:"")
label.frame=NSRect(x:110,y:40,width:610,height:180)
label.font = .monospacedSystemFont(ofSize:20,weight:.regular)
w.contentView!.addSubview(label);w.center();w.orderBack(nil)
print(w.windowNumber);fflush(stdout)
DispatchQueue.global().async{
 while let row=readLine(){
  DispatchQueue.main.async{label.stringValue=row.replacingOccurrences(of:"|",with:"\n")}
 }
}
app.run()
''')
    exe=app/'MacOS/PalmTerminal'
    sp.run(['swiftc',src,'-o',exe],check=True)
    src.write_text(Path('Watch.swift').read_text()
        .replace('io.github.lee-xeo.claude-cage',bid)
        .replace('for a in sorted{','for a in sorted where a.bundleIdentifier==cageID{'))
    sp.run(['swiftc',src,'-o',root/'watcher'],check=True)
    child=sp.Popen([exe],stdin=sp.PIPE,stdout=sp.PIPE,text=True)
    watcher=sp.Popen([root/'watcher'],stdin=sp.PIPE,stdout=sp.PIPE,text=True)
    try:
        target=dict(id=bid,pid=child.pid,window=int(child.stdout.readline()))
        query=json.dumps(dict(watch=[target],terminalSignals=True))+'\n'
        for expected,message in [('busy','Working... Esc to interrupt'),
            ('approval','Do you want to proceed?|1. Yes|2. No|Enter to confirm   Esc to cancel'),
            ('question','Which option?|Enter to select'),
            ('approval','是否允许执行？|允许一次|拒绝|回车确认'),
            ('done','Churned for 2m 9s · done 10:30|recap: test|turn off recaps')]:
            child.stdin.write(message+'\n');child.stdin.flush()
            start=time.monotonic()
            while time.monotonic()-start<38:
                watcher.stdin.write(query);watcher.stdin.flush()
                states=json.loads(watcher.stdout.readline())['states']
                if states and states[0]['state']==expected:break
                time.sleep(.32)
            else:raise AssertionError((expected,states))
            print('Captured',expected,round(1000*(time.monotonic()-start)),'ms',flush=True)
    finally:
        for proc in [child,watcher]:
            proc.terminate();proc.wait()
