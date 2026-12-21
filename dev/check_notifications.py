"""State-only terminal tests. Optional --sheet drives only our AppKit fixture."""
import json
import plistlib
import select
import subprocess as sp
import sys
import tempfile
import time
from pathlib import Path

with tempfile.TemporaryDirectory() as tmp:
    base=Path(tmp)
    watch=base/'main.swift'
    source=Path('Watch.swift').read_text()
    fixture_id='test.palm.dismiss'
    source=source.replace('let systemIDs:Set<String>=agentIDs.union([','let systemIDs:Set<String>=agentIDs.union(["test.palm.dismiss",',1)
    # No real notification is eligible for the integration check.
    source=source.replace('for a in sorted{','for a in sorted where a.bundleIdentifier=="test.palm.dismiss"{',1)
    watch.write_text(source.split('while let line=readLine()')[0]+'''
for lines in [["Churned for 2m 9s · done 10:30","recap: ..."],
              ["Worked for 1m", "done", "turn off recaps"],
              ["Done 8:09","bypass permissions on"]]{
 let r=terminalState(lines.map{$0.lowercased()})
 precondition(r["state"] as? String=="done" && r["completion"] != nil)
 precondition(r["preview"] as? String=="终端任务已完成")
}
let localized=terminalState(["Brewed for 4m 12s · done 오후 11:52","recap: test"])
let noisy=terminalState(["Brewed f or 4m 12s · done 24 11:52","recap: test"])
precondition(localized["state"] as? String=="done" && localized["completion"] as? String==noisy["completion"] as? String)
for text in ["todo: done", "done", "churned for 1m", "recap: summary","turn off recaps"]{
 precondition(terminalState([text])["state"] as? String=="unknown")
}
precondition(terminalState(["churned for 2m · done 8:00","recap: ...","esc to interrupt"])["state"] as? String=="busy")
for rows in [["Do you want to proceed?", "1. Yes", "2. No", "Esc to cancel"],
             ["是否允许执行？", "允许一次", "拒绝"],["Allow once","Enter to confirm","Esc to cancel"]]{
 let signal=terminalState(rows)
 precondition(signal["state"] as? String=="approval" && signal["promptID"] != nil)
}
precondition(terminalState(["Which option?", "Enter to select", "Esc to cancel"])["state"] as? String=="question")
precondition(terminalState(["Do you want to proceed?", "Yes No", "Esc to interrupt"])["state"] as? String=="busy")
precondition(permissionButton("确认执行","") && permissionButton("allow once","") && permissionButton("","approve-button"))
precondition(!permissionButton("完全权限","") && !permissionButton("停止环境",""))
var chat=ChatProgress()
precondition(chat.resolve("busy",now:0)=="busy")
precondition(chat.resolve("idle",now:1)=="unknown")
precondition(chat.resolve("question",now:2)=="question")
precondition(chat.resolve("busy",now:3)=="busy")
precondition(chat.resolve("idle",now:4)=="unknown")
precondition(chat.resolve("idle",now:5)=="done")
precondition(chat.resolve("idle",now:6)=="done")
precondition(chat.resolve("approval",now:7)=="approval")
precondition(chat.resolve("idle",now:8)=="idle")
var card=ReplyCard()
card.observe("深度求索中，用时 5 分钟",button:false)
card.observe("提交",button:true)
precondition(!card.pending && card.processing)
card.observe("跳过",button:true)
precondition(card.pending)
for marker in ["等待你的操作 · 测试","输入你的答案","Enter your answer"]{
 var prompt=ReplyCard()
 prompt.observe(marker,button:true)
 precondition(prompt.pending)
}
precondition(isClose("关闭") && !isClose("允许") && !isClose("拒绝") && !isClose("关闭全部"))
print("signals OK");fflush(stdout)
while let line=readLine()'''+source.split('while let line=readLine()')[1])
    sp.run(['swiftc',watch,'-o',base/'watcher'],check=True)
    watcher=sp.Popen([base/'watcher'],stdin=sp.PIPE,stdout=sp.PIPE,text=True)
    def call(**q):
        watcher.stdin.write(json.dumps(q)+'\n');watcher.stdin.flush()
        return json.loads(watcher.stdout.readline())
    def current():
        return next((i for i in call()['dialogs'] if i['id']==fixture_id and i['pid']==child.pid),None)
    child=None
    try:
        assert watcher.stdout.readline().strip()=='signals OK'
        print('Cage terminal footer and close action filters OK')
        if '--sheet' not in sys.argv:sys.exit(0)
        app=base/'PalmDismiss.app/Contents'
        (app/'MacOS').mkdir(parents=True)
        (app/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier=fixture_id,CFBundleExecutable='PalmDismiss',CFBundlePackageType='APPL')))
        exe=app/'MacOS/PalmDismiss'
        watch.write_text(Path('Fixture.swift').read_text().replace('withTitle:"拒绝"','withTitle:"关闭"')
                         .replace('field.stringValue = r == .alertFirstButtonReturn ? "已允许":"已拒绝"',
                                  'print(r == .alertFirstButtonReturn ? "wrong":"closed");fflush(stdout)')
                         .replace('w.makeKeyAndOrderFront(nil)','w.orderBack(nil)')
                         .replace(';app.run()', ';t.ask();app.run()'))
        if '--permission' in sys.argv:
            watch.write_text(watch.read_text().replace('withTitle:"允许"', 'withTitle:"打开系统设置"')
                             .replace('withTitle:"关闭"', 'withTitle:"拒绝"'))
        sp.run(['swiftc',watch,'-o',exe],check=True)
        child=sp.Popen([exe],stdout=sp.PIPE,text=True)
        for _ in range(25):
            time.sleep(.12)
            item=current()
            if item:break
        if '--permission' in sys.argv:
            assert item and item['protected'] and item['system'],item
            assert not item['closable'] and not item['buttons']
            assert '高清桌面' in item['lines'][0]
            print('Permission sheet routed to desktop without any remote AX actions')
            sys.exit(0)
        assert item and item['system'] and item['closable'],item
        key=item['event']
        assert 'error' in call(_closeNotification='stale')
        assert current()['event']==key
        reply=call(_closeNotification=key)
        assert reply.get('ok'),reply
        assert select.select([child.stdout],[],[],2)[0] and child.stdout.readline().strip()=='closed'
        assert 'error' in call(_closeNotification=key)
        print('AppKit close only, stale and repeated action rejection OK')
    finally:
        for p in (watcher,child):
            if p:p.terminate();p.wait()
