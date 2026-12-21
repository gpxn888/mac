"""Independently followed windows, with no persistent notification content."""
import json
import re
import select
import subprocess
import threading
import time
from web_push import WebAlerts
from popup_alerts import PopupAlerts, filter_panels

LABELS = dict(approval='等待确认', question='需要回答', busy='进行中',
              idle='等待中', done='已完成', unknown='关注中')


def update(scan, target, previous):
    filter_panels(scan)
    state = next((s for s in scan.get('states', []) if all(
        s.get(k)==target[k] for k in ('id','pid','window'))), {})
    dialog = next((d for d in scan.get('dialogs', []) if
                   not d.get('banner') and d.get('pid')==target['pid'] and d.get('window',target['window'])==target['window']), None)
    kind = state.get('state','unknown')
    if state.get('promptID')=='screen-permission':kind='permission'
    if kind=='idle' and not state.get('terminal') and previous in ('busy','done'):
        kind='done'
    text = state.get('preview') or ''
    if dialog:
        kind='approval'
        text='\n'.join(dict.fromkeys(x for x in [dialog.get('title')]+dialog.get('lines',[]) if x))
    pending=kind in ('approval','question','done')
    return kind,dict(state=LABELS.get(kind,'关注中'),preview=(text or LABELS.get(kind,'关注中'))[:280],pending=pending)


def payload(content, live, name):
    if live:
        aps={'timestamp':int(time.time()),'event':'update','content-state':content,
             'stale-date':int(time.time())+300,'relevance-score':100 if content['pending'] else 1}
        if content['pending']:aps['alert']=dict(title='掌桌',body=content['state'],sound='default')
        return {'aps':aps}
    return {'aps':{'alert':{'title':name+' · '+content['state'],'body':content['preview']},
                   'category':'PALM_WATCH','sound':'default'}}


class Push:
    def __init__(self, state, pair):
        self.pair,self.state=pair,state
        self.current=None
        self.terminal={}
        self.web=WebAlerts(state,pair)
        self.popups=PopupAlerts(self.web)
        self.failure=0
        self.lock=threading.Lock()
        self.stop=threading.Event()
        self.sender=self.scanner=self.popup_scanner=None
        threading.Thread(target=self.scan_popups,daemon=True).start()
        threading.Thread(target=self.popups.sender,args=(self.stop,),daemon=True).start()
        self.thread=threading.Thread(target=self.run,daemon=True)
        self.thread.start()

    def configure(self, q):
        code=q.get('grant')
        if not self.pair.valid(code):return {'error':'请在 iPhone 重新配对'}
        with self.lock:
            if q.get('off') is True:
                self.current=None
                return {'ok':True}
            config=self.web.read()
            web=bool(config.get('subscription') and config.get('enabled') is True)
            local=q.get('localActivity') is True
            if not web and not local and not all((self.state/f).is_file() for f in ('apns.p8','apns.json')):
                return {'error':'Mac 尚未配置 APNs，当前仅前台更新'}
            try:
                if not web and not local and json.loads((self.state/'apns.json').read_text())['bundle'] != q['bundle']:
                    return {'error':'签名应用标识与 APNs 配置不符'}
            except (OSError,ValueError,KeyError):return {'error':'请检查 Mac 推送配置'}
            rows=q.get("watches",[q])
            if not isinstance(rows,list) or not rows:return {"error":"请选择要关注的窗口"}
            entries=[]
            identities=set();routes=set()
            for row in rows:
                if not isinstance(row,dict):return {"error":"窗口无效"}
                spec=dict(row,device=q.get("device",""),bundle=q.get("bundle",""))
                entry=self.entry(spec,web,local)
                if isinstance(entry,dict):return entry
                if len(rows)>1 and not entry[-1]:return {"error":"缺少窗口编号"}
                identity=tuple(entry[2][k] for k in ('id','pid','window'))
                if identity in identities or entry[-1] in routes:return {"error":"重复关注"}
                identities.add(identity);routes.add(entry[-1])
                entries.append(entry)
            self.entries=tuple(entries)
            self.failure=0
            return dict(ok=True,count=len(entries),web=web,liveRoutes=[e[-1] for e in entries if e[3][1]],live=any(e[3][1] for e in entries))

    @property
    def current(self):
        return next(iter(self.entries),None)

    @current.setter
    def current(self,item):
        self.entries=(item,) if item else ()

    def entry(self,q,web,local=False):
        target=q.get('target')
        if not isinstance(target,dict) or not isinstance(target.get('id'),str) or not all(
                type(target.get(k)) is int and target[k]>0 for k in ('pid','window')):
            return {'error':'窗口无效'}
        tokens=[q.get(k,'') for k in ('device','activity')]
        if web or local:
            # Web alerts and ActivityKit updates are separate channels.
            # Only forward the activity token for the configured bundle.
            live=''
            if tokens[1] and isinstance(tokens[1],str) and re.fullmatch('[a-f0-9]{32,512}',tokens[1]):
                try:
                    if (self.state/'apns.p8').is_file() and json.loads((self.state/'apns.json').read_text())['bundle']==q.get('bundle'):
                        live=tokens[1]
                except (OSError,KeyError,ValueError,TypeError):pass
            tokens=['web' if web else '',live]
        elif not any(tokens) or not all(isinstance(t,str) and (not t or re.fullmatch('[a-f0-9]{32,512}',t)) for t in tokens):
            return {'error':'请检查推送权限'}
        route=q.get('route','')
        if not isinstance(route,str) or (route and not re.fullmatch('[A-Fa-f0-9]{8}-(?:[A-Fa-f0-9]{4}-){3}[A-Fa-f0-9]{12}',route)):
            return {'error':'提醒编号无效'}
        ttl=q.get("ttl",28800)
        if type(ttl)!=int or not 0<ttl<=28800:return {"error":"关注期限无效"}
        target={k:target[k] for k in ("id","pid","window")}
        return (time.monotonic()+ttl,self.pair.active_digest(),target,tokens,str(q.get('name','Mac'))[:48],route)

    def call(self, field, binary, data):
        p=getattr(self,field)
        if p is None or p.poll() is not None:
            p=subprocess.Popen([binary],stdin=subprocess.PIPE,stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL,text=True)
            setattr(self,field,p)
        p.stdin.write(json.dumps(data)+'\n');p.stdin.flush()
        if not select.select([p.stdout],[],[],16)[0]:
            p.kill();p.wait()
            raise TimeoutError()
        return json.loads(p.stdout.readline())

    def scan_popups(self):
        # Neither a slow push endpoint nor an ActivityKit update can block detection.
        while not self.stop.wait(0.65):
            if not self.popups.enabled() or time.monotonic()-self.popups.foreground<1.2:continue
            try:
                digest=self.pair.active_digest()
                scan=self.call('popup_scanner','./watcher',{})
                self.popups.observe(scan,digest)
            except (ValueError,OSError):
                self.popups.failure=-1

    def merge_terminal(self,result,wanted):
        if not isinstance(wanted,list):return
        for item in self.entries:
            target=item[2]
            if target not in wanted or target['id']!='io.github.lee-xeo.claude-cage':continue
            state=dict(target,terminal=True,state='unknown',preview='等待终端状态')
            cache=self.terminal.get(item[-1])
            if cache and cache[0]==target and time.monotonic()-cache[1]<10:state=cache[2]
            rows=result.get('states',[])
            for i,row in enumerate(rows):
                if all(row.get(k)==target[k] for k in ('id','pid','window')):
                    if row.get('state')!='approval':rows[i]=state
                    break

    def run(self):
        slots={}
        while not self.stop.wait(0.75 if self.entries else 2):
            batch=self.entries
            if not batch:
                slots={};self.terminal={}
                continue
            now=time.monotonic()
            digest=self.pair.active_digest()
            active=tuple(row for row in batch if row[0]>now and row[1]==digest)
            if len(active)!=len(batch):
                with self.lock:
                    if self.entries is not batch:continue
                    self.entries=active
            if not active:continue
            targets=[entry[2] for entry in active]
            try:
                scan=self.call('scanner','./watcher',dict(watch=targets,active=targets[0]['id'],terminalSignals=True,watchOnly=True))
            except (ValueError,OSError):
                self.failure=-1
                continue
            filter_panels(scan)
            if self.entries is not active and self.entries!=active:continue
            # Preserve deduplication and backoff across re-registration and
            # adding or removing another watch. A new pairing gets new state.
            fresh={}
            cache={}
            for item in active:
                expiry,owner,target,tokens,name,route=item
                key=(owner,route,target['id'],target['pid'],target['window'])
                slot=slots.get(key) or Delivery()
                fresh[key]=slot
                signal=next((r for r in scan.get('states',[]) if all(
                    r.get(k)==target[k] for k in ('id','pid','window'))),{})
                if signal.get('terminal'):cache[route]=(target,time.monotonic(),signal)
                elif route in self.terminal and self.terminal[route][0]==target:cache[route]=self.terminal[route]
                if not signal and not any(d.get('pid')==target['pid'] and d.get('window')==target['window'] for d in scan.get('dialogs',[])):
                    continue
                if route in cache:self.terminal[route]=cache[route]
                try:slot.step(self,item,scan,signal)
                except (OSError,ValueError):slot.error=-1
            slots=fresh
            self.terminal=cache
            self.failure=next((v.error for v in slots.values() if v.error),0)

    def close(self):
        self.stop.set()
        for p in (self.sender,self.scanner,self.popup_scanner):
            if p and p.poll() is None:p.terminate()


class Delivery:
    def __init__(self):
        self.previous=''
        self.sent=[None,None]
        self.retry=[0,0]
        self.backoff=[4,4]
        self.pending=None
        self.error=0
        self.tokens=['','']

    def step(self,push,item,scan,signal):
        expiry,digest,target,tokens,name,route=item
        kind,content=update(scan,target,self.previous)
        if kind!='unknown':self.previous=kind
        dialog=any(d.get('pid')==target['pid'] and d.get('window')==target['window']
                   for d in scan.get('dialogs',[]))
        marker=(kind,signal.get('completion') or signal.get('promptID') or
                (content['preview'] if kind in ('approval','question') else ''))
        if kind=='unknown' and self.pending:
            marker,content=self.pending
        elif content['pending']:
            self.pending=(marker,content)
        elif kind!='unknown':
            self.sent[0]=None
            self.pending=None
        for i in (1,0):
            token=tokens[i]
            if not i and tokens[1] and self.sent[1]==content:continue
            if not token or item not in push.entries or push.pair.active_digest()!=digest:continue
            if self.tokens[i]!=token:
                self.tokens[i]=token;self.sent[i]=None;self.retry[i]=0
            if not i and (not content['pending'] or (dialog and token=='web' and push.popups.enabled())):continue
            identity=content if i else marker
            if (self.sent[i]==identity and not (i and content['pending'] and self.last_marker!=marker)) or time.monotonic()<self.retry[i]:continue
            msg=payload(content,bool(i),name)
            if not i and route:msg['route']=route
            if token=='web':
                status=push.web.notify(name,content,route)
            else:
                status=push.call('sender','./palm-push',dict(token=token,live=bool(i),
                                payload=json.dumps(msg,ensure_ascii=False)))
            self.error=0 if status==200 else status or -1
            if status in (404,410):self.retry[i]=expiry;continue
            if status==200:
                self.sent[i]=identity
                if i:self.last_marker=marker
                if not i:self.pending=None
                self.backoff[i]=4
                self.retry[i]=0
            else:
                self.retry[i]=time.monotonic()+max(60 if status==429 else 0,self.backoff[i])
                self.backoff[i]=min(120,2*self.backoff[i])
