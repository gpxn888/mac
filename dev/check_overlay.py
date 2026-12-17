"""Verify an actual floating AppKit panel in the iOS capture and hit-test path."""
import tempfile, subprocess as sp, pathlib, plistlib, time, select
from window_check import call
P=pathlib.Path
with tempfile.TemporaryDirectory() as tmp:
    d=P(tmp)
    app=d/'PanelCheck.app/Contents'
    (app/'MacOS').mkdir(parents=True)
    bid='test.palm.panel'
    (app/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier=bid,CFBundleName='PanelCheck',CFBundleExecutable='PanelCheck',CFBundlePackageType='APPL')))
    exe=app/'MacOS/PanelCheck'
    src=d/'main.swift'
    src.write_text('''import Cocoa
let app=NSApplication.shared
app.setActivationPolicy(.regular)
class Panel:NSView{
 override func mouseDown(with e:NSEvent){print("hit");fflush(stdout)}
 override func draw(_ r:NSRect){NSColor.black.setFill();bounds.fill()}
}
let w=NSWindow(contentRect:NSMakeRect(0,0,540,480),styleMask:[.titled,.closable],backing:.buffered,defer:false)
w.backgroundColor = .white
w.center();w.makeKeyAndOrderFront(nil)
let box=NSMakeRect(w.frame.midX-70,w.frame.midY-60,140,120)
let p=NSPanel(contentRect:box,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
p.level = .floating
p.contentView=Panel(frame:NSMakeRect(0,0,140,120))
w.addChildWindow(p,ordered:.above)
app.activate(ignoringOtherApps:true);app.run()
''')
    sp.run(['swiftc',src,'-o',exe],check=True)
    # Inspect two synthetic luma samples just before encoding. No frames saved.
    source=P('Stream.swift').read_text()
    src.write_text(source.replace('  if adaptive{\n   latest=image;', '''  CVPixelBufferLockBaseAddress(image,.readOnly)
  let base=CVPixelBufferGetBaseAddressOfPlane(image,0)!.assumingMemoryBound(to:UInt8.self)
  let offset=CVPixelBufferGetHeight(image)/2*CVPixelBufferGetBytesPerRowOfPlane(image,0)
  let width=CVPixelBufferGetWidth(image)
  if base[offset+width/2]<50 && base[offset+width/6]>200{exit(0)}
  CVPixelBufferUnlockBaseAddress(image,.readOnly)
  if adaptive{
   latest=image;'''))
    sp.run(['swiftc',src,'-o',d/'probe'],check=True)
    proc=sp.Popen([exe],stdout=sp.PIPE,text=True)
    try:
        time.sleep(1.5)
        call('apps')
        call('open',id=bid,mirror=True)
        time.sleep(.7)
        def live():return call('live',id=bid,originalUI=True)
        r=live()
        assert r["width"]==540
        with sp.Popen([d/'probe',str(r['pid']),str(r['window']),'2048','30','5000000','--app-ui'],stdout=sp.DEVNULL) as check:
            try:assert check.wait(timeout=6)==0
            finally:
                if check.poll() is None:check.kill()
        print('Original panel and parent pixels OK')
        result=call('touch',id=bid,kind='tap',originalUI=True,x=.5,y=.5,stamp=live()['stamp'])
        assert 'error' not in result,result.get('error')
        assert select.select([proc.stdout],[],[],2)[0] and proc.stdout.readline().strip()=='hit'
        print('Original child panel click OK')
    finally:
        proc.terminate();proc.wait()
