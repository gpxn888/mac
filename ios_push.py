"""An explicitly followed window, with no persistent notification content."""
import json
import re
import select
import subprocess
import threading
import time
from web_push import WebAlerts
from popup_alerts import PopupAlerts

LABELS = dict(approval='等待确认', question='需要回答', busy='进行中',
              idle='等待中', done='已完成', unknown='关注中')


def update(scan, target, previous):
    state = next((s for s in scan.get('states', []) if all(
        s.get(k)==target[k] for k in ('id','pid','window'))), {})
    dialog = next((d for d in scan.get('dialogs', []) if
                   d.get('pid')==target['pid'] or (d.get('system') and not state.get('terminal'))), None)
    kind = state.get('state','unknown')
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
        return {'aps':{'timestamp':int(time.time()),'event':'update','content-state':content}}
    return {'aps':{'alert':{'title':name+' · '+content['state'],'body':content['preview']},
                   'category':'PALM_WATCH','sound':'default'}}


class Push:
    def __init__(self, state, pair):
        self.pair,self.state=pair,state
        self.current=None
        self.terminal=None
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
            web=bool(self.web.read().get('subscription'))
            if not web and not all((self.state/f).is_file() for f in ('apns.p8','apns.json')):
                return {'error':'Mac 尚未配置 APNs，当前仅前台更新'}
            try:
                if not web and json.loads((self.state/'apns.json').read_text())['bundle'] != q['bundle']:
                    return {'error':'签名应用标识与 APNs 配置不符'}
            except (OSError,ValueError,KeyError):return {'error':'请检查 Mac 推送配置'}
            target=q.get('target')
            if not isinstance(target,dict) or not isinstance(target.get('id'),str) or not all(
                    type(target.get(k)) is int and target[k]>0 for k in ('pid','window')):
                return {'error':'窗口无效'}
            tokens=[q.get(k,'') for k in ('device','activity')]
            if web:
                # Web alerts and ActivityKit updates are separate channels.
                # Only forward the activity token for the configured bundle.
                live=''
                if tokens[1] and isinstance(tokens[1],str) and re.fullmatch('[a-f0-9]{32,512}',tokens[1]):
                    try:
                        if (self.state/'apns.p8').is_file() and json.loads((self.state/'apns.json').read_text())['bundle']==q.get('bundle'):
                            live=tokens[1]
                    except (OSError,KeyError,ValueError,TypeError):pass
                tokens=['web',live]
            elif not any(tokens) or not all(isinstance(t,str) and (not t or re.fullmatch('[a-f0-9]{32,512}',t)) for t in tokens):
                return {'error':'请检查推送权限'}
            route=q.get('route','')
            if not isinstance(route,str) or (route and not re.fullmatch('[A-Fa-f0-9]{8}-(?:[A-Fa-f0-9]{4}-){3}[A-Fa-f0-9]{12}',route)):
                return {'error':'提醒编号无效'}
            self.current=(time.monotonic()+8*3600,self.pair.active_digest(),target,
                          tokens,str(q.get('name','Mac'))[:48],route)
            self.failure=0
            return {'ok':True,'web':web,'live':bool(tokens[1])}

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
        while not self.stop.wait(1.1):
            if not self.popups.enabled() or time.monotonic()-self.popups.foreground<1.2:continue
            try:
                digest=self.pair.active_digest()
                scan=self.call('popup_scanner','./watcher',{})
                self.popups.observe(scan,digest)
            except (ValueError,OSError):
                self.popups.failure=-1

    def merge_terminal(self,result,wanted):
        item,cache=self.current,self.terminal
        if not item or not isinstance(wanted,list) or item[2] not in wanted:return
        if item[2].get('id')!='io.github.lee-xeo.claude-cage':return
        target=item[2]
        state=dict(target,terminal=True,state='unknown',preview='等待终端状态')
        if cache and cache[0]==target and time.monotonic()-cache[1]<10:
            state=cache[2]
        rows=result.get('states',[])
        for i,row in enumerate(rows):
            if all(row.get(k)==target[k] for k in ('id','pid','window')):
                if row.get('state')!='approval':rows[i]=state
                return

    def run(self):
        last=None
        while not self.stop.wait(2):
            item=self.current
            if not item:
                last=None
                continue
            global_alerts=self.popups.enabled()
            expiry,digest,target,tokens,name,route=item
            if time.monotonic()>expiry or digest!=self.pair.active_digest():
                with self.lock:
                    if self.current is item:self.current=None
                continue
            if last is None or last[1:]!=item[1:]:
                previous='';sent=[None,None];retry=[0,0];completion=None;self.terminal=None
                backoff=[4,4];pending_finish=None
            last=item
            try:
                scan=self.call('scanner','./watcher',{'watch':[target],'active':target['id'],'terminalSignals':True})
                if self.current is not item:continue
                signal=next((r for r in scan.get('states',[]) if r.get('terminal') and
                             all(r.get(k)==target[k] for k in ('id','pid','window'))),None)
                if signal:
                    self.terminal=(target,time.monotonic(),signal)
                    if signal.get('state')=='busy':
                        completion=None;pending_finish=None
                    if signal.get('state')=='done' and signal.get('completion')!=completion:
                        completion=signal.get('completion')
                        sent[0]=None
                previous,content=update(scan,target,previous)
                if signal and previous=='done':
                    pending_finish=content
                elif pending_finish and previous=='unknown':
                    # A brief OCR gap should not lose a failed delivery.
                    content=pending_finish
                routed=global_alerts and previous=='approval' and any(d.get('system') or d.get('pid')==target['pid']
                                             for d in scan.get('dialogs',[]))
                for i,token in enumerate(tokens):
                    if not token or self.current is not item:continue
                    if not i and (not content['pending'] or (routed and token=='web')):
                        # Brief OCR gaps or a hidden window must not repeat the last finish.
                        if not completion:sent[i]=None
                        continue
                    if sent[i]==content or time.monotonic()<retry[i]:continue
                    msg=payload(content,bool(i),name)
                    if not i and route:msg['route']=route
                    if token=='web':
                        status=self.web.notify(name,content,route)
                    else:
                        status=self.call('sender','./palm-push',dict(token=token,live=bool(i),
                            payload=json.dumps(msg,ensure_ascii=False)))
                    if status in (404,410):retry[i]=expiry;self.failure=status;continue
                    self.failure=0 if status==200 else status or -1
                    if status==200:
                        sent[i]=content
                        if not i:pending_finish=None
                        backoff[i]=4
                        retry[i]=time.monotonic()+(15 if i else 2)
                    else:
                        retry[i]=time.monotonic()+max(60 if status==429 else 0,backoff[i])
                        backoff[i]=min(120,2*backoff[i])
            except (ValueError,OSError):
                self.failure=-1
                self.stop.wait(2)

    def close(self):
        self.stop.set()
        for p in (self.sender,self.scanner,self.popup_scanner):
            if p and p.poll() is None:p.terminate()
