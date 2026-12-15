"""Replay anonymous shapes from the local test run to an isolated phone emulator."""
import json,os,secrets,subprocess as sp,sys,time,threading
from http.server import BaseHTTPRequestHandler,HTTPServer
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from native_view import prepare
from window_check import ids
adb=['adb','-s','emulator-5554']
def do(*args):
 return sp.check_output(adb+list(args),text=True,stderr=sp.DEVNULL)
assert do('shell','getprop','ro.kernel.qemu').strip()=='1'
assert 'tcp:18995' not in do('reverse','--list')
assert not do('shell','pm','list','packages','local.palmdesk.client').strip()
assert 'Success' in do('install','--no-incremental','native/PalmDesk.apk')
code=secrets.token_urlsafe(32)
pages={}
exits=[]
def safe(x):
 if isinstance(x,dict):
  for k,v in x.items():
   if k in ('value','label','text','meta','title','name') and isinstance(v,str) and v and v not in ('0','1'):
    x[k]='测试内容'*(1+min(len(v)//5,8))
   elif k=='cells' and isinstance(v,list) and v and isinstance(v[0],list):
    x[k]=[['单元格' for u in row] for row in v]
   else:safe(v)
 elif isinstance(x,list):
  for i in x:safe(i)
for tag,bid in ids.items():
 d=json.load(open(Path(os.environ['CHECKDIR'])/(tag+'.json')))
 prepare(d)
 page={'rows':[],'digest':tag,'ui':d['ui'],'pid':1}
 safe(page)
 pages[bid]=page
class H(BaseHTTPRequestHandler):
 def log_message(self,*a):pass
 def do_POST(self):
  q=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
  if q.get('code')==code:r=dict(token='test')
  elif q.get('cmd')=='apps':r=dict(apps=[dict(id=k,name='应用 '+t) for t,k in ids.items()])
  elif q.get('cmd')=='open':r=pages[q['id']]
  elif q.get('cmd')=='quit':
   exits.append((q.get('id'),q.get('pid')));r=dict(closed=True)
  else:r={}
  body=json.dumps(r).encode()
  self.send_response(200);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(body)));self.end_headers();self.wfile.write(body)
server=HTTPServer(('127.0.0.1',18997),H)
threading.Thread(target=server.serve_forever,daemon=True).start()
try:
 do('reverse','tcp:18995','tcp:18997')
 do('shell','am','start','-n','local.palmdesk.client/.Main','--es','pair',code)
 time.sleep(2)
 import xml.etree.ElementTree as ET,re
 def tree():
  s=do('exec-out','uiautomator','dump','/dev/tty');return ET.fromstring(s[:s.index('</hierarchy>')+12])
 def tap(root,text):
  el=next(v for v in root.iter('node') if text in (v.get('text'),v.get('content-desc')))
  x,y,X,Y=map(int,re.findall(r'\d+',el.get('bounds')))
  do('shell','input','tap',str((x+X)//2),str((y+Y)//2))
  time.sleep(.5)
 for tag,n in zip('dgcwse',['DeepSeek','ChatGPT','Cage','微信','系统设置','ego lite']):
  tap(tree(),n)
  time.sleep(.85)
  child=tree()
  assert any(v.get('content-desc')=='全部应用' for v in child.iter('node')),tag
  assert any(v.get('text','').startswith('测试内容') for v in child.iter('node')),tag
  print(tag,'Android OK',len(list(child.iter('node'))),flush=True)
  if tag=='e':
   tap(child,'更多操作')
   tap(tree(),'退出 '+n)
   assert not exits
   tap(tree(),'退出应用')
   assert exits==[(ids[tag],1)]
   assert any(v.get('text')==n for v in tree().iter('node'))
   print('Quit confirmation OK')
  else:
   do('shell','input','keyevent','4');time.sleep(.4)
finally:
 server.shutdown();do('reverse','--remove','tcp:18995');do('uninstall','local.palmdesk.client')
