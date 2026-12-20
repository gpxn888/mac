"""Disposable AppKit window, synthetic AI states and a genuine NSAlert sheet."""
import json, shutil, plistlib, subprocess as sp, tempfile, time, sys, select
from pathlib import Path

with tempfile.TemporaryDirectory() as tmp:
    bid='test.palm.watch'
    app=Path(tmp)/'AAPalmWatch.app/Contents'
    (app/'MacOS').mkdir(parents=True)
    (app/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier=bid,CFBundleExecutable='AAPalmWatch',CFBundlePackageType='APPL')))
    exe=app/'MacOS/AAPalmWatch'
    src=Path(tmp)/'main.swift'
    src.write_text(Path('Fixture.swift').read_text().replace('alert.beginSheetModal', 'alert.addButton(withTitle:"com.apple.keylayout.ABC");alert.beginSheetModal').replace('app.run()', """
let note=NSTextField(labelWithString:"准备就绪")
note.frame=NSRect(x:15,y:60,width:310,height:24)
w.contentView!.addSubview(note)
print(w.windowNumber);fflush(stdout)
DispatchQueue.global().async {
 while let cmd=readLine(){
  DispatchQueue.main.async{
   if cmd=="ask"{t.ask()}
   if cmd=="jump"{
    app.activate(ignoringOtherApps:true)
    let alert=NSAlert();alert.messageText="掌桌测试";alert.informativeText="切换应用测试"
    alert.addButton(withTitle:"打开测试窗口");alert.addButton(withTitle:"取消")
    alert.beginSheetModal(for:w){r in
     if r == .alertFirstButtonReturn{
      NSRunningApplication.runningApplications(withBundleIdentifier:"test.palm.other").first?.activate(options:[])
     }
    }
   }
   if cmd=="busy"{b.title="停止生成";note.stringValue="正在生成"}
   if cmd=="done"{b.title="询问";note.stringValue="本轮回复完成"}
   if cmd=="question"{b.title="询问";note.stringValue="请选择 UI 色调？"}
   if cmd=="result"{print(field.stringValue=="已拒绝" ? "rejected":"pending");fflush(stdout)}
  }
 }
}
app.activate(ignoringOtherApps:true)
app.run()"""))
    sp.run(['swiftc',src,'-o',exe],check=True)
    def start(command):
        return sp.Popen(command,stdin=sp.PIPE,stdout=sp.PIPE,text=True)
    other=Path(tmp)/'AAPalmOther.app/Contents'
    shutil.copytree(app,other)
    (other/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier='test.palm.other',CFBundleName='AAPalmOther',CFBundleExecutable='AAPalmOther',CFBundlePackageType='APPL')))
    (other/'MacOS/AAPalmWatch').rename(other/'MacOS/AAPalmOther')
    second=start([other/'MacOS/AAPalmOther'])
    second.stdout.readline()
    proc=start([exe])
    watcher=start(['./watcher'])
    def trigger(s):
        proc.stdin.write(s+'\n');proc.stdin.flush();time.sleep(.45)
    try:
        target=dict(id=bid,pid=proc.pid,window=int(proc.stdout.readline()))
        def scan(**kw):
            watcher.stdin.write(json.dumps(dict(watch=[target],**kw))+'\n');watcher.stdin.flush()
            return json.loads(watcher.stdout.readline())
        def popup():
            return next((d for d in scan()['dialogs'] if d['id']==bid),None)
        if '--tablet' in sys.argv:
            print('ready',flush=True)
            for line in sys.stdin:
                if line.strip()=='end':break
                trigger(line.strip())
                if line.strip()=='result':print(proc.stdout.readline().strip(),flush=True)
        else:
            for _ in range(12):
                if scan()["states"]:break
                time.sleep(.2)
            else:raise AssertionError("fixture not observable")
            # The real fixture comes last, beyond the old three/four item limits.
            batch=[dict(target,window=-i) for i in range(1,9)]+[target]
            seen=False
            for _ in range(3):
                watcher.stdin.write(json.dumps(dict(watch=batch))+'\n');watcher.stdin.flush()
                seen |= any(r.get('window')==target['window'] for r in json.loads(watcher.stdout.readline())['states'])
            assert seen
            print('Round-robin ninth window OK',flush=True)
            for state in ['busy','done','question']:
                trigger(state)
                states=scan()['states']
                assert states and states[0]['state']==state,(state,[r['state'] for r in states])
                if state=='question':assert states[0]['preview']=='请选择 UI 色调？'
                print(state,'OK',flush=True)
            trigger('ask')
            item=popup()
            assert item and '是否继续测试？' in item['lines'] and (item.get('alert') or item.get('modal'))
            request=dict(cmd='open',id=bid,targetPid=target['pid'],native=True,
                         targetWindow=item.get('targetWindow',item['window']))
            result=json.loads(sp.check_output(['./bridge'],input=json.dumps(request)+'\n',text=True))
            assert 'error' not in result,result
            print('Open original modal via notification target OK')
            assert not any(b['title'].startswith('com.apple.keylayout.') for b in item['buttons'])
            button=next(b for b in item['buttons'] if b['title']=='拒绝')
            assert scan(press=button['key']).get('ok')
            assert 'error' in scan(press=button['key'])
            trigger('result')
            assert proc.stdout.readline().strip()=='rejected' and popup() is None
            print('Sheet, reject, stale guard OK')
            trigger('jump')
            button=next(b for b in popup()['buttons'] if b['title']=='打开测试窗口')
            result=scan(press=button['key'])
            assert result.get('jump')=='test.palm.other' and result.get('pid')==second.pid
            print('Cross-application jump OK')
            second.stdin.write('ask\n');second.stdin.flush()
            trigger('ask')
            both={a['id']:a for a in scan()['dialogs'] if a['id'] in {bid,'test.palm.other'}}
            assert len(both)==2 and both[bid]['event']!=both['test.palm.other']['event']
            for name in (bid,'test.palm.other'):
                button=next(b for b in both[name]['buttons'] if b['title']=='拒绝')
                assert scan(press=button['key']).get('ok')
            print('Concurrent modal routing OK')
    finally:
        for child in [watcher,proc,second]:
            child.terminate();child.wait()
