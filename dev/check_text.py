"""Text, focus and lifecycle checks using a disposable AppKit application."""
from pathlib import Path
import os, json, plistlib, subprocess as sp, sys, tempfile, time
from window_check import call

with tempfile.TemporaryDirectory() as tmp:
    app=Path(tmp)/'AAPalmText.app/Contents'
    bid='test.palm.text'
    (app/'MacOS').mkdir(parents=True)
    (app/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier=bid,CFBundleExecutable='AAPalmText',CFBundlePackageType='APPL')))
    path=app/'MacOS/AAPalmText'
    src=Path(tmp)/'main.swift'
    src.write_text(Path('Mapping.swift').read_text().replace('[.borderless]','[.borderless,.resizable]').replace(
        'w.contentView!.addSubview(field)','''field.frame=NSRect(x:80,y:30,width:640,height:60)
 field.font=NSFont.monospacedSystemFont(ofSize:28,weight:.regular)
 w.contentView!.addSubview(field)
 let label=NSTextField(labelWithString:"掌桌只读测试")
 label.frame=NSRect(x:80,y:240,width:350,height:40)
 w.contentView!.addSubview(label)
 let second=NSTextField(frame:NSRect(x:80,y:350,width:640,height:60))
 w.contentView!.addSubview(second)
 let password=NSSecureTextField(frame:NSRect(x:80,y:425,width:640,height:60))
 w.contentView!.addSubview(password)
 if let fixture=ProcessInfo.processInfo.environment["PALM_TEST_RECEIPT"]{
  _=NotificationCenter.default.addObserver(forName:NSControl.textDidChangeNotification,object:password,queue:.main){_ in
   if password.stringValue=="Test42"{try? "ok".write(toFile:fixture+".window.secure",atomically:true,encoding:.utf8)}
  }
 }''').replace('print(value=="掌桌 Test" ? "inserted" : value=="掌桌 Tes" ? "deleted" : "unexpected")','print("length",value.count,value=="Hello" ? "match":"")'))
    if '--timing' in sys.argv:
        src.write_text(src.read_text().replace('w.makeKeyAndOrderFront(nil)', """
let button=NSButton(title:"Test",target:nil,action:nil)
button.frame=NSRect(x:320,y:130,width:160,height:45)
w.contentView!.addSubview(button)
w.makeKeyAndOrderFront(nil)"""))
    if os.getenv('PALM_TEST_BOARD'):
        src.write_text(src.read_text().replace('[.borderless,.resizable]', '[.borderless,.resizable,.miniaturizable]').replace('w.makeKeyAndOrderFront(nil)','''
let testBoard=NSPasteboard(name:NSPasteboard.Name(ProcessInfo.processInfo.environment["PALM_TEST_BOARD"]!))
let command=ProcessInfo.processInfo.environment["PALM_TEST_RECEIPT"]!+".window"
let timer=Timer.scheduledTimer(withTimeInterval:0.04,repeats:true){_ in
 guard let op=try? String(contentsOfFile:command,encoding:.utf8) else{return}
 if op=="hide"{app.hide(nil)}
 if op=="minimize"{w.miniaturize(nil)}
 if (op=="hide" && app.isHidden) || (op=="minimize" && w.isMiniaturized){
  try? FileManager.default.removeItem(atPath:command)
 }
}
let monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){event in
 if event.keyCode==9 && event.modifierFlags.contains(.command){
  if let items=testBoard.pasteboardItems,items.count==4,
      items.compactMap({$0.string(forType:.fileURL).flatMap{URL(string:$0)?.lastPathComponent}})==["left.png","note.bin","right.png","clip.mov"],
      items[0].data(forType:.png) != nil,items[2].data(forType:.png) != nil,items[3].data(forType:.png)==nil{
   try? "ok".write(toFile:command+".mixed",atomically:true,encoding:.utf8)
  }
  if NSImage(pasteboard:testBoard) != nil,testBoard.string(forType:.string)==nil,testBoard.data(forType:.fileURL)==nil{
   try? "image".write(toFile:ProcessInfo.processInfo.environment["PALM_TEST_RECEIPT"]!,atomically:true,encoding:.utf8)
  }
  return nil
 }
 return event
}
w.makeKeyAndOrderFront(nil)'''))
    if os.getenv("PALM_STEADY"):
        src.write_text(src.read_text().replace("app.run()", "DispatchQueue.main.asyncAfter(deadline:.now()+0.5){w.makeFirstResponder(nil)};app.run()"))
    sp.run(['swiftc',src,'-o',path],check=True)
    proc=sp.Popen([path,'--input','--text'])
    try:
        if '--tablet' in sys.argv:
            print('ready',flush=True)
            proc.wait(timeout=540)
        else:
            for _ in range(20):
                if any(a['id']==bid for a in call('apps')['apps']):break
                time.sleep(.25)
            assert call('appState',id=bid)['pid']==proc.pid
            call('open',id=bid,mirror=True)
            def send(kind,**kw):
                stamp=call('live',id=bid)['stamp']
                return call('touch',id=bid,kind=kind,stamp=stamp,**kw)
            if '--timing' in sys.argv:
                import statistics
                times={}
                def measure(name,kind,**args):
                    stamp=call('live',id=bid)['stamp']
                    start=time.monotonic()
                    result=call('touch',id=bid,stamp=stamp,kind=kind,originalUI=True,**args)
                    times.setdefault(name,[]).append((time.monotonic()-start)*1000)
                    assert 'error' not in result,result.get('error')
                    return result
                for i in range(8):
                    assert not measure('button','tap',x=.5,y=.30,detectEditor=True).get('editable')
                    f=measure('field','tap',x=.25,y=.11,detectEditor=True)
                    assert f.get('editable')
                    measure('text','type',text='中🙂',keyEvents=True,focus=f['focus'])
                    measure('scroll','scroll',x=.7,y=.4,dy=40 if i%2 else -40)
                time.sleep(.12)
                assert not send('selectAll',focus=f['focus'])
                time.sleep(.10)
                assert send('copy')['clipboard']=='中🙂'*8
                for name,values in times.items():
                    print(name,'median ms',round(statistics.median(values),1))
                sys.exit(0)
            f=send('tap',x=.25,y=.11,detectEditor=True)
            assert f.get('editable'),f.get('error')
            for part in ['Hello','掌桌','🙂']:
                assert not send('type',text=part,keyEvents=True,focus=f['focus'])
            time.sleep(.1)
            assert not send('selectAll',focus=f['focus'])
            time.sleep(.1)
            assert send('copy')['clipboard']=='Hello掌桌🙂'
            assert not send('tap',x=.76,y=.11,detectEditor=True).get('error')
            assert not send('selectText',x=.104,y=.11,end=dict(x=.235,y=.11))
            time.sleep(.15)
            first=send('copy').get('clipboard','')
            assert first=="Hello",(len(first),"Hello掌桌🙂".find(first))
            print('IME + selection OK')
            assert not send('selectText',x=.104,y=.11,end=dict(x=.21,y=.11),originalUI=True,preview=True)
            selection=send('selectText',x=.104,y=.11,end=dict(x=.235,y=.11),originalUI=True)
            assert not selection.get('error')
            time.sleep(.1)
            selected=send('copy')['clipboard']
            assert selected=='Hello'
            editor=send('context',x=.3,y=.76,originalUI=True)
            assert editor.get('editable')
            assert not send('paste',text=selected,focus=editor['focus'])
            assert not send('selectAll',focus=editor['focus'])
            time.sleep(.1)
            assert send('copy')['clipboard']==selected
            assert not send('context',x=.15,y=.52,originalUI=True).get('error')
            assert send('copy',originalUI=True).get('clipboard')=='掌桌只读测试'
            print('Selection preview, adjustment and paste into second field OK')
            assert 'error' in send('type',text='blocked',focus=f['focus'])
            assert 'editable' not in send('tap',x=.3,y=.9,detectEditor=True)
            assert 'error' in send('keyboard',manual=True)
            print('Focus and password guards OK')
            assert 'error' in call('quit',id=bid,pid=-1,fromHome=True)
            assert call('quit',id=bid,pid=proc.pid,fromHome=True).get('quitting')
            proc.wait(timeout=4)
            print('Guarded app exit OK')
    finally:
        if proc.poll() is None:proc.terminate();proc.wait(timeout=5)
