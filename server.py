import select, socket, socketserver, hashlib, os, json, ssl, secrets, subprocess as sp, time, threading, ipaddress, tempfile, base64, sys
from pathlib import Path
from native_view import prepare
from connection_health import Health, remote_catalog
health=Health()
from transfers import Inbox, TransferGate, COMMANDS, CHUNK
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
os.chdir(Path(__file__).resolve().parent)
os.umask(0o077)
native='--native' in sys.argv
lan=sys.argv[sys.argv.index('--lan')+1] if native and '--lan' in sys.argv else None
if lan:
 addr=ipaddress.IPv4Address(lan)
 if not any(addr in ipaddress.ip_network(cidr) for cidr in ('10.0.0.0/8','172.16.0.0/12','192.168.0.0/16','100.64.0.0/10')):
  raise SystemExit('请选择局域网或私有组网 IPv4 地址')
remote_mode=bool(lan and '--relay' in sys.argv)
relay=pairing=public=peer=None
ios_mode=bool(lan and '--ios' in sys.argv)
iphone=push=None
network=None
grant=None
grant_end=0
desktop=False
desktopDisplay=0
usb='--usb' in sys.argv or native
local='--test' in sys.argv or usb
def out(*cmd): return sp.check_output(cmd,text=True).strip()
ip='127.0.0.1' if local else out('ipconfig','getifaddr',out('route','get','default').split('interface: ')[1].split()[0])
if not ipaddress.ip_address(ip).is_private: raise SystemExit('请连接私人局域网')
port=18995 if native else 18994 if usb else 18993 if local else 18992
origin=f'http://{ip}:{port}' if usb else f'https://{ip}:{port}'
code=secrets.token_urlsafe(32)
until=time.monotonic()+300
# One session per independent pairing. Only an explicit open/desktop takes control.
sessions={}
session_lock=threading.Lock()
owner=None
phone_peer=None

def issue(role):
 if role=="ios":inbox.invalidate()
 credential=secrets.token_urlsafe(32)
 with session_lock:sessions[role]=(credential,time.monotonic())
 return credential

def identify(header):
 with session_lock:return identify_locked(header)

def identify_locked(header):
 if not header or not header.isascii():return None
 now=time.monotonic()
 for role,(credential,seen) in list(sessions.items()):
  if now-seen>=1800:
   del sessions[role]
  elif secrets.compare_digest(header,'Bearer '+credential):
   sessions[role]=(credential,now)
   return role
 return None

def release(role):
 global owner,desktop
 if owner==role:
  if live:live.stop()
  desktop=False
  owner=None

lock=threading.Lock()
inbox=TransferGate(Inbox(Path.home()/'Downloads'/'掌桌接收',Path.home()/'Library'/'Application Support'/'PalmDesk'/'掌桌接收'))
def expire_uploads():
 while True:
  time.sleep(30)
  inbox.expire()
if lan:threading.Thread(target=expire_uploads,daemon=True).start()
from live_host import LiveHost, fit_extension
live=LiveHost(lock) if native else None
watch_lock=threading.Lock()
observers={}
def monitor(q):
 with watch_lock:
  with lock:
   auth_header=q.pop('_session',None)
   role=identify(auth_header)
   if not role:return {'error':'连接已改变'}
  # A helper can exit after poll(). Retry a read once, never replay actions.
  for attempt in range(2):
   observer=observers.get(role)
   if observer is None or observer.poll() is not None:
    observer=observers[role]=sp.Popen(['./watcher'],stdin=sp.PIPE,stdout=sp.PIPE,text=True)
   try:
    observer.stdin.write(json.dumps(q)+'\n');observer.stdin.flush()
    if not select.select([observer.stdout],[],[],4)[0]:
     observer.kill();observer.wait()
     return {'error':'Mac 弹窗检测超时，正在重启检测服务'}
    return json.loads(observer.stdout.readline())
   except (OSError,ValueError):
    observers.pop(role,None)
    if observer.poll() is None:observer.kill()
    observer.wait()
    if attempt or 'press' in q or '_closeNotification' in q:
     return {'error':'Mac 弹窗检测已中断，请刷新窗口状态'}
    with lock:
     if identify(auth_header)!=role:return {'error':'连接已改变'}
def rpc(q):
 global worker
 if worker.poll()!=None: raise RuntimeError('请重启掌桌')
 worker.stdin.write(json.dumps(q)+'\n');worker.stdin.flush()
 return json.loads(worker.stdout.readline())
class SecureServer(ThreadingHTTPServer):
 def __init__(self,*args):
  self.slots=threading.BoundedSemaphore(20)
  super().__init__(*args)
 def process_request(self,request,client_address):
  if not self.slots.acquire(False):
   request.close();return
  try:super().process_request(request,client_address)
  except Exception:
   self.slots.release();raise
 def process_request_thread(self,request,client_address):
  try:self.tls_request(request,client_address)
  finally:self.slots.release()
 # Handshake on the per-connection thread, so a stalled peer cannot block USB.
 def tls_request(self,request,client_address):
  started=time.monotonic()
  request.settimeout(18 if self is public else 10)
  try:
   conn=ctx.wrap_socket(request,server_side=True)
  except (OSError,ssl.SSLError):
   if self is public:health.note("tls-failed",started)
   elif self is wire_host:health.note('usb-tls-failed',started)
   elif self is net:health.note('lan-tls-failed',started)
   request.close()
   return
  if self is public:health.note("tls",started)
  super().process_request_thread(conn,client_address)

class Handler(BaseHTTPRequestHandler):
 def log_message(self,*a): pass
 def reply(self,data,status=200):
  page=isinstance(data,bytes)
  if not page:data=json.dumps(data,sort_keys=True,ensure_ascii=False,separators=(",",":")).encode()
  self.send_response(status)
  if isinstance(self.server,SecureServer) and status!=200:
   self.send_header('Connection','close')
  self.send_header('Content-Type',('text/html' if page else 'application/json')+'; charset=utf-8')
  self.send_header('Cache-Control','no-store')
  self.send_header('Content-Security-Policy',"default-src 'none'; connect-src 'self'; img-src data:; script-src 'unsafe-inline'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'")
  self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
 def do_GET(self):
  if native:return self.reply({},404)
  if self.path=='/':
   html=Path('phone.html').read_text().replace('/*VIEWER_CSS*/',Path('viewer.css').read_text()).replace('/*VIEWER_JS*/',Path('viewer.js').read_text())
   return self.reply(html.encode())
  self.reply({},404)
 def do_POST(self):
  global code,owner,grant,grant_end,desktop,desktopDisplay
  secure=isinstance(self.server,SecureServer)
  if self.path!='/api' or self.headers.get('Origin')!=origin or self.headers.get('Content-Type')!='application/json':return self.reply({},403)
  try:
   n=int(self.headers.get('Content-Length',0))
   auth=self.headers.get('Authorization')
   # Foundation can JSON-escape every slash in a base64 chunk of 0xff bytes.
   if self.headers.get('Transfer-Encoding') or not 0<n<=CHUNK//3*8+1024:raise ValueError()
   if n>=180000:
    if not secure or not iphone:return self.reply({},403)
    with lock:
     if identify(auth)!='ios':return self.reply({},401)
   q=json.loads(self.rfile.read(n))
   if n>=180000 and q.get('cmd')!='transferChunk':raise ValueError()
   if native:q['native']=True
   cmd=q.get('cmd')
   if self.server is public and cmd in ('probe','resume','peer','apps'):
    health.note(cmd)
   if isinstance(cmd,str) and cmd.startswith('macClipboard'):return self.reply({},403)
   # Probe authentication must not queue behind AX, capture or file I/O.
   if native and cmd=='probe':
    if not identify(auth):return self.reply({},401)
    return self.reply({"ok":True})
   if cmd in COMMANDS:
    if not secure or not iphone:return self.reply({},403)
    with lock:
     role=identify(auth)
     if not role:return self.reply({},401)
     if role!='ios':return self.reply({},403)
     generation=inbox.generation
    def clipboard_rpc(request):
     with lock:
      if identify(auth)!='ios' or generation is not inbox.generation:return {'error':'连接已切换'}
      return rpc(request)
    output=inbox.run(generation,q,clipboard_rpc)
    if identify(auth)!='ios':return self.reply({},401)
    return self.reply(output)
   if secure and push and cmd=='webAlert':
    with lock:
     if identify(auth)!='ios':return self.reply({},401)
    result=push.web.configure(q)
    if 'error' not in result and q.get('action') in ('bind','remove','popups','test'):push.popups.reset()
    return self.reply(result)
   if native and secure and cmd=='watchWindows':
    with lock:
     if identify(auth)!='ios':return self.reply({},401)
     return self.reply(rpc(dict(cmd='watchWindows',native=True,id=q.get('id'))))
   if native and secure and push and cmd=='dismissPopup':
    with lock:
     if identify(auth)!='ios':return self.reply({},401)
     digest=iphone.active_digest()
    event=push.popups.take_close(q.get('route'),digest)
    if not event:return self.reply({'error':'提示已过期或不支持关闭'})
    return self.reply(monitor(dict(_session=auth,_closeNotification=event)))
   if native and cmd=='monitor':
    q.pop('_closeNotification',None)
    q.pop('terminalSignals',None)
    q.pop('_sampled',None)
    with lock:
     if not identify(auth):return self.reply({},401)
     mobile=identify(auth)=='ios'
     digest=iphone.active_digest() if mobile and iphone else ''
     q['_session']=auth
     if mobile and secure and q.get('watch'):
      q['terminalSignals']=True
      if push:
       # Still scan the windows for sheets and buttons, skip duplicate AX/OCR work.
       q['_sampled']=[{k:r[k] for k in ('id','pid','window')} for r in push.recent(q['watch'],digest)]
    from popup_alerts import filter_panels
    result=filter_panels(monitor(q))
    if secure and mobile and q.get("instances") is True and "error" not in result:
     with lock:
      if identify(auth)!="ios":return self.reply({},401)
      if owner is None and q.get('visible') is True:live.renew_standby()
      result.update(rpc(dict(cmd="runningSlots")))
    if mobile and push and q.get('popupVersion')==1 and not q.get('press') and 'error' not in result:
     result['popups']=push.popups.observe(result,digest,q.get('visible') is True)
     result['popupError']=push.popups.failure if push.popups.enabled() else 0
     if not q.get('watch'):result.pop('dialogs',None)
    elif mobile and q.get('active') and not q.get('press') and not q.get('watch'):
     result['dialogs']=[item for item in result.get('dialogs',[]) if item.get('id')!=q['active']]
    if secure and mobile and push and q.get('watch'):
     result['watchRoutes']=[e[-1] for e in push.entries if e[1]==digest and e[0]>time.monotonic()]
     push.merge_samples(result,q['watch'],digest)
     result['iosPushError']=push.failure
    return self.reply(result)
   if secure and cmd=='peer' and peer:
    with lock:
     role=identify(auth)
     if not role:return self.reply({},401)
     route=phone_peer if role=='ios' and phone_peer else peer
    start=time.monotonic()
    answer=route.answer(q.get('offer'))
    health.note('answer' if answer else 'no-answer',start)
    return self.reply(answer)
   if native and cmd=='video':
    def authorize():
     if owner and identify(auth)==owner:
      if (q.get('id')=='@desktop')!=desktop:return None
      q['originalUI']=owner=='ios'
      return rpc(dict(cmd='live',id=q.get('id'),native=True,display=desktopDisplay,originalUI=owner=='ios'))
    return live.serve(self,q,authorize)
   with lock:
    now=time.monotonic()
    if secure and self.server is net and iphone and q.get('cmd')=='iosPair':
     secret=iphone.exchange(q.get('ticket'))
     if not secret:return self.reply({},401)
     release('ios')
     return self.reply({'token':issue('ios'),'grant':secret})
    if secure and q.get('cmd')=='resume':
     supplied=q.get('grant')
     if not isinstance(supplied,str) or not supplied.isascii():return self.reply({},401)
     role='android'
     if iphone and iphone.valid(supplied):role='ios'
     elif pairing:
      if not pairing.valid(supplied):return self.reply({},401)
     elif not grant or now>=grant_end or not secrets.compare_digest(grant,supplied):return self.reply({},401)
     if self.server is public:health.note('authenticated')
     elif self.server is net:health.note('lan-authenticated')
     elif self.server is wire_host:health.note('usb-authenticated')
     return self.reply({'token':issue(role),'lanHost':lan,'peer':bool(peer),'fastInput':True,'monitor':True})
    if not secure and code and now<until and q.get('code')==code:
     token=issue('android' if native else 'browser');code=None
     print('已配对',self.client_address[0],flush=True)
     response={'token':token,'fastInput':True,'monitor':True}
     if network:
      grant=pairing.issue() if pairing else secrets.token_urlsafe(32);grant_end=now+7*86400
      response['network']=dict(network,grant=grant)
     return self.reply(response)
    if "code" in q:return self.reply({"error":"配对码已失效"},401)
    role=identify(auth)
    if not role:return self.reply({'error':'登录已过期，请重新连接'},401)
    if secure and push and cmd=='popupTarget':
     if role!='ios':return self.reply({},403)
     return self.reply(push.popups.target(q.get('route')))
    if secure and push and cmd=='iosWatch':
     if role!='ios':return self.reply({},403)
     return self.reply(push.configure(q))
    if cmd=='bye':
     release(role)
     with session_lock:sessions.pop(role,None)
     if role=='ios':
      inbox.invalidate()
      if iphone:iphone.revoke()
      if phone_peer:phone_peer.stop()
     else:
      if pairing:pairing.revoke()
      if peer:peer.stop()
      grant=None
     return self.reply({})
    if native:
     if cmd in ('open','desktop'):
      fast=role=='ios' and (cmd=='open' and q.get('fast') is True or cmd=='desktop' and q.get('prepare') is True)
      if fast and owner==role and live.display and live.fast:
       live.park()
      else:live.stop(keep_idle=fast and owner in (None,role))
      owner=role;desktop=cmd=='desktop'
      if desktop:
       desktopDisplay=q.get('display',0) if role=='ios' else 0
       if type(desktopDisplay)!=int or not 0<=desktopDisplay<=0xffffffff:desktopDisplay=0
       if fast:
        first=rpc(dict(cmd='live',id='@desktop',display=desktopDisplay,native=True,originalUI=True))
        if 'stamp' in first:return self.reply({'initial':live.prepare(first,q)})
       return self.reply({})
     elif cmd in ('apps','leave','quit') and not (cmd=='apps' and role=='ios' and q.get('keepWindow') is True):
      if role==owner=='ios' and cmd=='leave' and q.get('warm') is True:
       live.park();owner=None;desktop=False
      else:release(role)
      if cmd=='leave':return self.reply({})
     elif cmd in ('live','touch','cycle','action','menu','visual') or (cmd=='nativeSync' and q.get('id')):
      if owner!=role:
       return self.reply({'error':'窗口控制权已切换，请在首页重新打开应用','closed':True})
      if cmd=='cycle':live.stop()
     if q.get('id')=='@desktop' and (not desktop or q.get('cmd') not in ('live','touch') or 'fit' in q):return self.reply({},403)
     if q.get('cmd') in ('live','touch') and (q.get('id')=='@desktop')!=desktop:return self.reply({},403)
     if q.get('cmd') not in ('nativeSync','apps','icons','appState','open','action','alerts','quit','menu','visual','live','touch','cycle'):return self.reply({},400)
     q['native']=True
     if q.get('id')=='@desktop':q['display']=desktopDisplay
     if cmd=='touch':
      if q.get('kind')=='pasteMac' and role!='ios':return self.reply({},403)
      q['originalUI']=role=='ios'
      if role=='ios' and q.get('kind')=='type':q['keyEvents']=True
      if role=='ios' and q.get('kind')=='keyboard':q['manual']=True
     q['mirror']=q.get('cmd')=='open' and q.get('picture') is True
     if q.get('cmd')=='live' and q.get('dimensions') is True:
      return self.reply(rpc(dict(cmd='live',id=q.get('id'),dimensions=True)))
     if q.get('cmd')=='live' and q.get('regions') is True:
      return self.reply(rpc(dict(cmd='live',id=q.get('id'),regions=True)))
     if q.get('cmd')=='live':
      d=rpc(dict(cmd='live',id=q.get('id'),native=True,display=desktopDisplay,originalUI=owner=='ios',editor=q.get('editor') if owner=='ios' else None))
      if d.get('waitingWindow'):return self.reply(d)
      if 'error' in d or d.get('closed') or d.get('missingWindow'):
       live.stop()
       return self.reply(d)
      if q.get('fit') is not None:
       if q['fit']:
        if q.get('stamp')!=d.get('stamp'):return self.reply({'error':'窗口已变化，请重新选择'})
        q['fast']=role=='ios'
        if not live.move(d,q):return self.reply({'error':'窗口或显示器不支持此次调整，请检查 Mac 窗口状态'})
       else:live.stop()
       d=rpc(dict(cmd='live',id=q.get('id'),native=True,display=desktopDisplay,originalUI=owner=='ios'))
      if 'stamp' not in d:return self.reply(d)
      if q.get('alerts') and not desktop:
       popup=rpc(dict(cmd='alerts',native=True,quick=True))
       if popup:d['popup']=popup
      if d.get("stamp")==q.get("videoStamp"):live.feedback(q.get("videoDelay"))
      return self.reply(live.observe(d))
    # Overlap empty display startup with the authorized catalog lookup.
    if secure and native and role=='ios' and cmd=='apps' and (owner is None or owner==role and q.get('keepWindow') is True) and q.get('instances') is True and isinstance(q.get('cachedIcons'),list):
     live.standby()
    res=rpc(q)
    # One authenticated round trip for activation, initial layout and geometry.
    # The video endpoint still rechecks the active target and stamp independently.
    if native and cmd=='open' and owner==role=='ios' and q.get('fast') is True and q.get('prepare') is True and q['mirror'] and 'name' in res:
     probe=dict(cmd='live',id=q.get('id'),native=True,originalUI=True)
     first=rpc(probe)
     size=[q.get(k) for k in ('fitW','fitH')]
     fit='stamp' in first and not first.get('childWindow') and all(type(v) is int and 120<=v<=1920 for v in size)
     with live.during_layout(first if fit else None,q) as warm:
      if fit:
       original=(first.get('pid'),first.get('window'))
       moved=live.move(first,dict(fitW=size[0],fitH=size[1],layout='virtual',fast=True))
       first=rpc(probe)
       if moved and 'stamp' in first and (first.get('pid'),first.get('window'))==original:
        extra=fit_extension(first,size,q.get('fitAspect'))
        if extra:
         extended=live.move(first,dict(fitW=extra[0],fitH=extra[1],layout='virtual',fast=True))
         first=rpc(probe)
         if extended and (first.get('pid'),first.get('window'))==original:first['fitExtended']=True
       first['preparedFit']=size
      if 'stamp' in first:res['initial']=live.prepare(first,q,warm)
    if self.server is public and role=='ios' and cmd=='apps' and q.get('compactIcons') is True:
     remote_catalog(res)
     health.note('catalog-ready')
    if native and "rows" in res:
     digest=hashlib.sha256(json.dumps(res,sort_keys=True,ensure_ascii=False).encode()).hexdigest()
     if q.get("known")==digest:res={"unchanged":True}
     else:
      res["digest"]=digest
      prepare(res)
      if res.get("ui"):
       res.pop("containers",None)
       res.pop("rows",None)
       res["rows"]=[]
   self.reply(res)
  except Exception:self.reply({'error':'请求失败，请刷新或重启掌桌'},400)
class NetworkHandler(Handler):
 disable_nagle_algorithm=True
 # Keep authenticated RPC connections alive across gestures. Video explicitly closes.
 protocol_version='HTTP/1.1'

def pair_native():
 global code,until,adb,grant
 ids=[x.split()[0] for x in out('adb','devices').splitlines() if x.endswith('\tdevice') and not x.startswith('emulator-') and ':' not in x]
 if len(ids)!=1:raise RuntimeError("请只连接一台已授权 USB 调试的 Android 设备")
 adb=['adb','-s',ids[0]]
 if not out(*adb,'shell','pm','path','local.palmdesk.client').startswith('package:'):
  raise RuntimeError("请先在平板上安装 native/PalmDesk.apk")
 sp.run(adb+['reverse',f'tcp:{port}',f'tcp:{port}'],check=True)
 with lock:
  release('android')
  with session_lock:sessions.pop('android',None)
  grant=None
  code=secrets.token_urlsafe(32)
  until=time.monotonic()+300
  sp.run(adb+['shell','am','start','-n','local.palmdesk.client/.Main','--es','pair',code],stdout=sp.DEVNULL,check=True)

if native:
 state=Path.home()/'.local/share/palmdesk'
 state.mkdir(mode=0o700,parents=True,exist_ok=True)
 control=str(state/'reconnect.sock')
 if os.path.exists(control):
  try:
   with socket.socket(socket.AF_UNIX) as client:
    client.settimeout(10);client.connect(control);client.sendall(b'wan!' if remote_mode else b'net!' if lan else b'pair')
    print(client.recv(512).decode())
   sys.exit(0)
  except ConnectionRefusedError:os.unlink(control)
 class Reconnect(socketserver.BaseRequestHandler):
  def handle(self):
   self.request.settimeout(2)
   command=self.request.recv(4)
   if command==b'hook':
    if not push:return
    try:
     with self.request.makefile('rb') as stream:
      line=stream.readline(256)
     if line.endswith(b'\n') and push.hook(json.loads(line)):self.request.sendall(b'ok')
    except (OSError,ValueError,RecursionError):pass
    return
   if command==b'diag':
    log=health.snapshot()
    if push:log.append(dict(stage="monitoring",count=len(push.entries),web=push.popups.enabled()))
    if push and push.popups.last_status:
     log.append(dict(stage='popup-web-'+str(push.popups.last_status),ago=None,ms=None))
    self.request.sendall(json.dumps(log).encode());return
   if command==b'ios!':
    if iphone and net:
     with lock:self.request.sendall(json.dumps(iphone.invite(network)).encode())
    else:self.request.sendall(b'network required')
    return
   if command==b'stop':
    self.request.sendall('正在停止掌桌'.encode())
    srv.shutdown()
    return
   if command==b'wan!':
    if not remote_mode:
     self.request.sendall('请先停止现有服务，再启动掌桌异地'.encode());return
    command=b'net!'
   if command==b'net!' and not network:
    self.request.sendall('已运行 USB 服务，请先停止再启动网络版'.encode());return
   if command not in (b'pair',b'net!'):return
   try:
    pair_native();self.request.sendall('已重新连接掌桌原生'.encode())
   except Exception as e:self.request.sendall(('无法配对，请检查 USB 设备和安装状态').encode())
with tempfile.TemporaryDirectory() as tmp:
 d=Path(tmp)
 cfg=d/'conf'
 cfg.write_text(f'[req]\ndistinguished_name=dn\nprompt=no\nx509_extensions=ext\n[dn]\nCN={ip}\n[ext]\nsubjectAltName=IP:{ip}\nbasicConstraints=CA:FALSE\n')
 if remote_mode or ios_mode:
  d=state/'identity'
  d.mkdir(mode=0o700,exist_ok=True)
 if not (d/'cert').exists() or not (d/'key').exists() or sp.call(['openssl','x509','-in',d/'cert','-noout','-checkend','7776000'],stdout=sp.DEVNULL):
  sp.run(['openssl','req','-newkey','rsa:2048','-nodes','-x509','-days','365' if remote_mode or ios_mode else '8' if lan else '2','-config',cfg,'-keyout',d/'key','-out',d/'cert'],stderr=sp.DEVNULL,check=True)
 ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER);ctx.load_cert_chain(d/'cert',d/'key')
 srv=ThreadingHTTPServer((ip,port),Handler)
 if not usb:srv.socket=ctx.wrap_socket(srv.socket,server_side=True)
 net=cable=wire_host=listener=None
 if lan:
  ctx.minimum_version=ssl.TLSVersion.TLSv1_2
  pin=hashlib.sha256(ssl.PEM_cert_to_DER_cert((d/'cert').read_text())).hexdigest()
  net=SecureServer((lan,18996),NetworkHandler)
  network={'host':lan,'port':18996,'pin':pin}
  from ios_pair import IOSPair
  iphone=IOSPair(state,pin)
  from ios_push import Push
  push=Push(state,iphone)
  if lan!='127.0.0.1':
   from cable import Cable
   wire_host=SecureServer(('127.0.0.1',0),NetworkHandler)
   threading.Thread(target=wire_host.serve_forever,daemon=True).start()
   cable=Cable(iphone,wire_host.server_port)
  if remote_mode:
   from relay import Pairing, Relay
   pairing=Pairing(state,pin)
   public=SecureServer(('127.0.0.1',0),NetworkHandler)
   relay=Relay((state/'relay-host').read_text().strip(),public.server_port)
   network['remote']=relay.host
   if os.access('./palm-peer',os.X_OK):
    from peer_link import Peer
    peer=Peer(relay.host,public.server_port)
    phone_peer=Peer(relay.host,public.server_port)
  print('掌桌 HTTPS',lan,18996,'仅接受已配对设备或一次性扫码',flush=True)
  threading.Thread(target=net.serve_forever,daemon=True).start()
  if lan!='127.0.0.1':
   from lan_listener import LanListener, address
   def publish_lan(server,host):
    global net,lan
    with lock:
     net,lan=server,host
     network['host']=host
     health.note('lan-up' if host else 'lan-down')
   for iface in ('en0','en1'):
    if address((iface,))==lan:
     listener=LanListener(net,lambda addr:SecureServer(addr,NetworkHandler),publish_lan,pin,iface)
     listener.thread.start()
     break
 worker=sp.Popen(['./bridge'],stdin=sp.PIPE,stdout=sp.PIPE,text=True)
 url=origin+'/#'+code
 if native:
  if ios_mode:
   code=None
  elif not pairing or not (pairing.active_digest() or iphone.active_digest()):
   pair_native()
  else:
   code=None
   print('使用已有配对，无需 USB；再次运行掌桌异地可插线换绑',flush=True)
  if relay:
   threading.Thread(target=public.serve_forever,daemon=True).start()
   relay.thread.start()
  ctrl=socketserver.UnixStreamServer(control,Reconnect)
  threading.Thread(target=ctrl.serve_forever,daemon=True).start()
  if ios_mode and "--quiet-login" not in sys.argv:sp.Popen([sys.executable,'ios_pair.py'])
  print("掌桌原生已启动，按 Control+C 停止",flush=True)
 elif usb:
  dev=out('adb','devices').splitlines()
  ids=[x.split()[0] for x in dev if x.endswith('\tdevice') and not x.startswith('emulator-') and ':' not in x]
  if len(ids)!=1:raise SystemExit('请只连接一台已授权的 USB 设备')
  adb=['adb','-s',ids[0]]
  sp.run(adb+['reverse',f'tcp:{port}',f'tcp:{port}'],check=True)
  sp.run(adb+['shell','am','start','-a','android.intent.action.VIEW','-d',url],stdout=sp.DEVNULL,check=True)
  print('掌桌 USB 已启动，Control+C 停止',flush=True)
 elif local: print(url,flush=True)
 else:
  sp.run(['./bridge',d/'qr.png'],input=url+'\n',text=True,check=True)
  qr=base64.b64encode((d/'qr.png').read_bytes()).decode()
  fp=out('openssl','x509','-in',d/'cert','-noout','-fingerprint','-sha256').split('=')[-1]
  page=d/'pair.html'
  page.write_text(f"""<meta charset=utf-8><title>掌桌 · 连接手机</title><body style="background:#102e31;color:white;text-align:center;font:17px system-ui;padding:5vh"><h1>掌桌 · PalmDesk</h1>手机连接同一私人 Wi-Fi，5 分钟内扫码<br><p><img width=310 style="border:24px solid white;border-radius:24px" src="data:image/png;base64,{qr}"></p>{origin}<p>仅供本人扫码，持码者可控制本机应用。首次连接请核对自签证书 SHA-256 指纹。</p><code>{fp}</code><p>保持终端运行 · 按 Control + C 断开</p>""")
  print(origin,'请保持窗口运行，按 Control + C 停止。',flush=True)
  sp.run(['open',page])
 try:srv.serve_forever()
 except KeyboardInterrupt:pass
 finally:
  if push:push.close()
  if peer:peer.stop()
  if phone_peer:phone_peer.stop()
  if relay:
   relay.close();public.shutdown();public.server_close()
  if cable:cable.closed.set();wire_host.shutdown();wire_host.server_close()
  if listener:listener.close()
  if net:net.shutdown();net.server_close()
  inbox.invalidate()
  inbox.expire()
  if native:live.stop()
  for observer in observers.values():observer.terminate()
  worker.terminate();srv.server_close()
  if native:
   ctrl.shutdown();ctrl.server_close();os.unlink(control)
  if usb and 'adb' in globals():sp.run(adb+['reverse','--remove',f'tcp:{port}'])
