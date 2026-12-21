"""Use disposable native panels. Never open or save a file."""
import json, plistlib, subprocess as sp, tempfile, time
from pathlib import Path

with tempfile.TemporaryDirectory() as tmp:
    base=Path(tmp)
    app=base/'Fixture.app/Contents'
    (app/'MacOS').mkdir(parents=True)
    exe=app/'MacOS/PanelFixture'
    bundle='test.palm.other'
    (app/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier=bundle,CFBundleExecutable=exe.name,CFBundlePackageType='APPL')))
    main=base/'main.swift'
    main.write_text("""
import Cocoa
let app=NSApplication.shared
app.setActivationPolicy(.regular)
let w=NSWindow(contentRect:NSRect(x:30,y:40,width:660,height:500),styleMask:[.titled,.closable],backing:.buffered,defer:false)
w.orderBack(nil)
let kind=CommandLine.arguments.last!
if kind=="alert"{
 let a=NSAlert();a.messageText="替换已有文件？"
 a.addButton(withTitle:"替换");a.addButton(withTitle:"取消")
 a.beginSheetModal(for:w){_ in}
}else{
 let p:NSSavePanel=kind=="open" ? NSOpenPanel():NSSavePanel()
 p.directoryURL=URL(fileURLWithPath:CommandLine.arguments[1])
 p.beginSheetModal(for:w){_ in}
}
app.run()
""")
    sp.run(['swiftc',main,'-o',exe],check=True)
    # Prove AX saw the sheet even in the negative cases.
    source=Path('Watch.swift').read_text().replace('for a in sorted{','for a in sorted where a.bundleIdentifier=="test.palm.other"{')
    source=source.replace('let previousCount=dialogs.count','dialogs.append(["fixture":!roots.isEmpty]);let previousCount=dialogs.count')
    main.write_text(source)
    sp.run(['swiftc',main,'-o',base/'watcher'],check=True)
    (base/'empty').mkdir()
    for kind in ('open','save','alert'):
        child=sp.Popen([exe,base/'empty',kind],stderr=sp.DEVNULL)
        try:
            time.sleep(2.4)
            for _ in range(2):
                response=sp.check_output([base/'watcher'],input=b'{}\n')
                rows=json.loads(response)['dialogs']
                assert any(r.get('fixture') for r in rows),kind+' AX fixture missing'
                dialogs=[r for r in rows if r.get('id')==bundle]
                print(kind,len(dialogs),flush=True)
                assert bool(dialogs)==(kind=='alert'),kind
                if dialogs:assert dialogs[0].get('alert') and dialogs[0]['window']
                time.sleep(.25)
        finally:child.terminate();child.wait()
