"""Use a fresh emulator, Chinese macOS Calculator set to 0 and Clock world view.
Real Android -> AX integration. Does not start timers or save calculations.
Run from project root. Requires a dedicated emulator without PalmDesk installed.
"""
from http.server import BaseHTTPRequestHandler,HTTPServer
from pathlib import Path
import json, re, secrets, subprocess, sys, threading, time, xml.etree.ElementTree as ET
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from native_view import prepare
from window_check import call

calc='com.apple.calculator'
clock='com.apple.clock'
device=['adb','-s','emulator-5554']
def adb(*args):
    return subprocess.check_output(device+list(args),text=True)
def tree():
    for attempt in range(3):
        raw=adb('exec-out','uiautomator','dump','/dev/tty')
        if '</hierarchy>' in raw:break
        time.sleep(.5)
    return ET.fromstring(raw[:raw.index('</hierarchy>')+12])
def locate(s):
    for i in range(2):
        match=[n for n in tree().iter('node') if s in (n.get('text'),n.get('content-desc'))]
        if match:return match[0]
    raise AssertionError('missing '+s)
def tap(s):
    n=locate(s)
    x,y,X,Y=map(int,re.findall(r'\d+',n.get('bounds')))
    adb('shell','input','tap',str((x+X)//2),str((y+Y)//2))
    time.sleep(.6)
def labels():
    return [r.get('text') for r in tree().iter('node')]
code=secrets.token_urlsafe(32)
token=secrets.token_urlsafe(32)
allowed={}
apps=[a for a in call('apps')['apps'] if a['id'] in (calc,clock)]
class Handler(BaseHTTPRequestHandler):
    def log_message(self,*args):pass
    def do_POST(self):
        global code
        q=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        cmd=q.get('cmd');aid=q.get('id')
        if code and q.get('code')==code:
            out={'token':token};code=None
        elif self.headers.get('Authorization')!='Bearer '+token:
            self.send_error(403);return
        elif cmd=='apps':out={'apps':apps}
        elif cmd=='nativeSync' and not aid:out={}
        elif aid not in (calc,clock):self.send_error(403);return
        elif cmd=='menu' and 'execute' not in q:
            out=call('menu',id=aid,pid=q['pid'],path=q['path'])
        elif cmd in ('open','action','nativeSync'):
            if cmd=='action':
                assert q['key'] in allowed.get(aid,set())
                out=call(cmd,id=aid,key=q['key'])
            else:out=call(cmd,id=aid)
            if 'rows' in out:
                allowed[aid]={r['key'] for r in out['rows'] if r['label'] in ('7','加','2','全部清除','清除','秒表','世界时钟')}
                prepare(out)
                out.pop('containers',None);out['rows']=[]
                out['digest']=str(hash(json.dumps(out['ui'],sort_keys=True)))
                if out['digest']==q.get('known'):out={'unchanged':True}
        else:self.send_error(403);return
        body=json.dumps(out).encode()
        self.send_response(200);self.send_header('Content-Length',str(len(body)));self.end_headers();self.wfile.write(body)

if __name__=='__main__':
    assert adb('shell','getprop','ro.kernel.qemu').strip()=='1'
    assert 'tcp:18995' not in adb('reverse','--list')
    assert not adb('shell','pm','list','packages','local.palmdesk.client').strip()
    server=HTTPServer(('127.0.0.1',18997),Handler)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    assert 'Success' in adb('install','--no-incremental','native/PalmDesk.apk')
    try:
        adb('reverse','tcp:18995','tcp:18997')
        adb('shell','am','start','-n','local.palmdesk.client/.Main','--es','pair',code)
        time.sleep(2)
        tap(next(a['name'] for a in apps if a['id']==calc))
        assert labels().count('0')==2, 'requires a clear display'
        for k in ('7','加','2'):tap(k)
        screen=labels()
        print('expression', [s for s in screen if '7' in s or '9' in s],flush=True)
        assert any('7' in s and '2' in s for s in screen)
        tap('全部清除' if any(n.get('content-desc')=='全部清除' for n in tree().iter('node')) else '清除')
        if '7 +' in labels():tap('全部清除')
        assert labels().count('0')==2
        tap('更多操作');tap('Mac 菜单栏');tap('编辑  ›');locate('‹  上一级')
        print('menu drilldown OK',flush=True)
        adb('shell','input','keyevent','4')
        tap('全部应用');tap(next(a['name'] for a in apps if a['id']==clock))
        assert locate('世界时钟').get('selected')=='true'
        tap('秒表');assert locate('秒表').get('selected')=='true'
        tap('世界时钟');assert locate('世界时钟').get('selected')=='true'
        print('tabs round trip OK',flush=True)
    finally:
        server.shutdown();adb('reverse','--remove','tcp:18995');adb('uninstall','local.palmdesk.client')
