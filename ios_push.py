"""Independently followed windows, with no persistent notification content."""
from concurrent.futures import ThreadPoolExecutor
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
    if kind=='idle' and not state.get('resolved') and not state.get('terminal') and previous in ('busy','done'):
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
        self.samples={}
        self.hooks={}
        self.web=WebAlerts(state,pair)
        self.popups=PopupAlerts(self.web)
        self.failure=0
        self.lock=threading.Lock()
        self.stop=threading.Event()
        self.scanner=self.popup_scanner=None
        self.senders={}
        self.outbox=ThreadPoolExecutor(max_workers=3,thread_name_prefix='watch-send')
        threading.Thread(target=self.scan_popups,daemon=True).start()
        threading.Thread(target=self.popups.sender,args=(self.stop,),daemon=True).start()
        self.thread=threading.Thread(target=self.run,args=(self.outbox,),daemon=True)
        self.thread.start()

    def configure(self, q):
        code=q.get('grant')
        if not self.pair.valid(code):return {'error':'请在 iPhone 重新配对'}
        with self.lock:
            if q.get('off') is True:
                self.current=None
                self.hooks={}
                self.samples={}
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
                # Legacy clients intentionally support independent windows.
                identity=entry[2]['id'] if q.get('onePerApp') is True else tuple(entry[2][k] for k in ('id','pid','window'))
                if identity in identities or entry[-1] in routes:return {"error":"重复关注"}
                identities.add(identity);routes.add(entry[-1])
                entries.append(entry)
            self.entries=tuple(entries)
            self.hooks={key:v for key,v in self.hooks.items() if any(
                key==(entry[1],entry[-1]) and entry[2]==v[0] for entry in entries)}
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
        # Each worker exclusively owns its APNs pipe, including its response.
        sender=field=='sender'
        worker=threading.get_ident()
        p=self.senders.get(worker) if sender else getattr(self,field)
        if p is None or p.poll() is not None:
            p=subprocess.Popen([binary],stdin=subprocess.PIPE,stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL,text=True)
            if sender:
                with self.lock:
                    if self.stop.is_set():
                        p.terminate()
                        raise InterruptedError()
                    self.senders[worker]=p
            else:setattr(self,field,p)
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

    def hook(self,row):
        # A local CLI explicitly names a watched PID and window. Never infer
        # the destination from the current frontmost app or a window title.
        if not isinstance(row,dict) or any(type(row.get(k)) is not int for k in ('pid','window')):return False
        session=row.get('session')
        if not isinstance(session,str) or not re.fullmatch('[0-9a-f]{64}',session):return False
        kind=row.get('kind')
        if kind not in ('busy','approval','question','done'):return False
        with self.lock:
            now=time.monotonic()
            owner=self.pair.active_digest()
            matches=[e for e in self.entries if e[1]==owner and e[0]>now and
                     all(e[2][k]==row[k] for k in ('pid','window'))]
            if len(matches)!=1:return False
            entry=matches[0]
            key=(owner,entry[-1])
            last=self.hooks.get(key)
            if last and last[1]!=session and last[2]>now:return False
            if last and last[1]==session and last[3]['state']==kind and last[2]>now:return True
            state=dict(entry[2],state=kind,resolved=True,preview=LABELS[kind])
            if kind!='busy':
                state['completion' if kind=='done' else 'promptID']='cli-'+str(time.monotonic_ns())
            self.hooks[key]=(entry[2],session,now+(8 if kind=='busy' else 30),state)
            return True

    def apply_hooks(self,scan,active):
        with self.lock:
            now=time.monotonic()
            for _,owner,target,_,_,route in active:
                item=self.hooks.get((owner,route))
                if not item or item[0]!=target or now>=item[2]:continue
                rows=scan.setdefault('states',[])
                current=next((r for r in rows if all(r.get(k)==v for k,v in target.items())),None)
                if current and current.get('state') in ('question','approval') and item[3]['state'] in ('busy','done'):continue
                if current is not None:rows.remove(current)
                rows.append(item[3])

    def recent(self,wanted,digest):
        # A scan visits a bounded slice. Other windows may be absent from this
        # response even when they have a newer result in the background worker.
        if not isinstance(wanted,list) or not digest or digest!=self.pair.active_digest():return []
        now=time.monotonic()
        rows=[]
        for expires,owner,target,_,_,route in self.entries:
            if owner!=digest or now>=expires or target not in wanted:continue
            cached=self.samples.get((owner,route))
            if cached and cached[0]==target and now-cached[1]<4:
                rows.append(cached[2])
        return rows

    def merge_samples(self,result,wanted,digest):
        if 'error' in result:return
        rows=result.setdefault('states',[])
        for cached in self.recent(wanted,digest):
            def matches(row):
                return all(row.get(k)==cached[k] for k in ('id','pid','window'))
            current=next((r for r in rows if matches(r)),None)
            # The current poll's dialog wins even when the worker has just
            # completed a task on that window. Never attach text from a dialog.
            dialog=next((d for d in result.get('dialogs',[]) if not d.get('banner') and matches(d)),None)
            if dialog:
                state={k:cached[k] for k in ('id','pid','window')}
                state.update(state='approval',promptID=dialog.get('event',''),preview='请查看窗口中的提示')
            elif current and current.get('state')!='unknown':continue
            else:state=cached
            if current is not None:rows.remove(current)
            rows.append(state)

    def run(self,outbox=None):
        slots={}
        while not self.stop.wait(0.75 if self.entries else 2):
            batch=self.entries
            if not batch:
                slots={};self.samples={}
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
            if getattr(self,"hooks",None):self.apply_hooks(scan,active)
            # Preserve deduplication and backoff across re-registration and
            # adding or removing another watch. A new pairing gets new state.
            fresh={}
            cache={}
            for _,owner,target,_,_,route in active:
                key=(owner,route)
                row=next((r for r in scan.get('states',[]) if all(r.get(k)==v for k,v in target.items())),None)
                old=self.samples.get(key)
                if row and row.get('state')!='unknown':
                    cache[key]=(target,time.monotonic(),row)
                elif old and old[0]==target and time.monotonic()-old[1]<4:
                    cache[key]=old
            # Publish all windows before any potentially slow APNs send.
            self.samples=cache
            for item in active:
                expiry,owner,target,tokens,name,route=item
                key=(owner,route,target['id'],target['pid'],target['window'])
                slot=slots.get(key) or Delivery()
                fresh[key]=slot
                signal=next((r for r in scan.get('states',[]) if all(
                    r.get(k)==target[k] for k in ('id','pid','window'))),{})
                if not signal and not any(d.get('pid')==target['pid'] and d.get('window')==target['window'] for d in scan.get('dialogs',[])):
                    continue
                if outbox is None:
                    slot.step(self,item,scan,signal)
                elif any(tokens):
                    # Do not retain other windows' contents in a pending job.
                    dialogs=[d for d in scan.get('dialogs',[]) if d.get('pid')==target['pid']
                             and d.get('window',target['window'])==target['window']]
                    if signal.get('state')=='unknown' and not dialogs and not slot.pending:continue
                    snapshot=dict(states=[signal],dialogs=dialogs)
                    slot.enqueue(outbox,self,item,snapshot,signal)
            slots=fresh
            self.failure=next((v.error for v in slots.values() if v.error),0)

    def close(self):
        self.stop.set()
        with self.lock:senders=list(self.senders.values())
        self.outbox.shutdown(wait=False,cancel_futures=True)
        for p in (*senders,self.scanner,self.popup_scanner):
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
        self.lock=threading.Lock()
        self.running=False
        self.next_job=None

    def enqueue(self,outbox,push,item,scan,signal):
        # One worker and one replaceable snapshot per window. Never let a
        # delayed request build up a queue of obsolete approvals.
        with self.lock:
            if push.stop.is_set():return
            if signal.get('state')=='unknown' and not scan.get('dialogs') and self.next_job:return
            self.next_job=(item,scan,signal)
            if self.running:return
            self.running=True
            try:outbox.submit(self.drain,push)
            except RuntimeError:
                self.running=False
                if not push.stop.is_set():raise

    def drain(self,push):
        while True:
            with self.lock:
                job,self.next_job=self.next_job,None
                if job is None or push.stop.is_set():
                    self.running=False
                    return
            item,scan,signal=job
            if item not in push.entries or item[0]<=time.monotonic():continue
            try:self.step(push,item,scan,signal)
            except Exception:
                # A failed worker future would leave this slot permanently busy.
                self.error=-1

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
            if expiry<=time.monotonic() or (self.running and push.stop.is_set()):return
            if not i and tokens[1]:
                if self.sent[1]==content and self.last_marker==marker:continue
                # A slow Live Activity request can outlive its approval.
                with self.lock:
                    if self.next_job and self.next_job[1]!=scan:return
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
