"""Short-lived, pairing-scoped popup routes. No window text is persisted."""
import hashlib
import json
import threading
import time
import uuid


def file_panel(d):
    if d.get('protected') or d.get('banner'):return False
    labels={(b.get('title') or '').strip().casefold().rstrip('….') for b in d.get('buttons',[])}
    if labels & {'覆盖','替换','replace','overwrite','删除','delete','允许','拒绝','deny','allow','不允许','打开系统设置','open system settings','不保存','不存储',"don't save","don’t save"}:return False
    actions={'打开','open','存储','保存','save','选择','choose','选取','select','上传','upload','另存为','save as','导入','import','导出','export','选择文件','choose file','choose folder','选取文件夹'}
    title=(d.get('title') or '').strip().casefold().rstrip('….')
    return ('openandsavepanel' in d.get('id','').lower() or title in actions or
            bool(labels & {'取消','cancel'} and labels & actions))


def filter_panels(scan):
    dialogs=scan.get('dialogs',[])
    removed={d['event'] for d in dialogs if d.get('event') and (file_panel(d) or d.get('banner'))}
    for state in scan.get('states',[]):
        if state.get('state')=='approval' and state.get('promptID') in removed:
            state.update(state='unknown',preview='',promptID='')
    if dialogs:scan['dialogs']=[d for d in dialogs if not file_panel(d)]
    return scan


def presentation(d):
    if file_panel(d):return None
    if d.get('id') in ('test.palm.text','test.palm.watch','test.palm.other'):return None
    protected = bool(d.get('protected'))
    important = protected or (not d.get('banner') and bool(d.get('modal') or d.get('alert')))
    buttons = [b.get('title') for b in d.get('buttons',[]) if b.get('title')]
    lines = [s.strip() for s in d.get('lines',[]) if s.strip()]
    # Emoji grids, input-source palettes and open/save sidebars are not alerts.
    if d.get('banner') and any('掌桌提醒' in s for s in [d.get('title','')]+lines):
        return None  # Never push a mirrored copy of our own notification.
    if not (protected or d.get('banner')):
        if not buttons and (not important or not lines or len(lines)>5):
            return None
        if len(lines)>8 and sum(len(s)<12 for s in lines)>len(lines)*0.7:
            return None
    source = d.get('source') or 'Mac'
    title = (d.get('title') or '').strip()
    pieces = ([title] if title and title!=source else [])+lines
    summary = ' · '.join(dict.fromkeys(pieces))[:160] or '请查看原窗口'
    if protected:
        source='Mac 系统授权'
        topic='屏幕录制' if title.lower() in ('录屏','屏幕录制','screen recording') else '系统授权'
        summary=topic+'请求，轻点进入高清桌面确认或拒绝'
    return dict(id=d['id'],pid=d['pid'],window=d.get('targetWindow',d.get('window',0)),source=source,
                summary=summary,important=important,system=protected or bool(d.get('system')),protected=protected)


class PopupAlerts:
    def __init__(self,web):
        self.web=web
        self.lock=threading.Lock()
        self.rows={}
        self.digest=''
        self.failure=0
        self.foreground=0
        self.next_send=0
        self.last_status=0

    def enabled(self):
        config=self.web.read()
        return bool(config.get('enabled') is True and config.get('subscription') and config.get('popups'))

    def observe(self,scan,digest,visible=False):
        now=time.monotonic()
        result=[]
        with self.lock:
            if not digest or digest!=self.web.pair.active_digest():return []
            if digest!=self.digest:
                self.digest=digest
                self.rows.clear()
                self.failure=self.next_send=0
            if visible:self.foreground=now
            self.rows={k:v for k,v in self.rows.items() if now-v['seen']<600}
            for d in scan.get('dialogs',[])[:32]:
                dest=presentation(d)
                if not dest:continue
                # Swift's AX hashes are process-specific. Compare stable data
                # across the foreground and background scanners instead.
                fingerprint=hashlib.sha256(json.dumps(dest,sort_keys=True).encode()).digest()
                row=self.rows.get(fingerprint)
                replaced=visible and row and row.get('foreground_event') and row['foreground_event']!=d.get('event')
                if not row or replaced or now-row['seen']>6:
                    row=dict(route=str(uuid.uuid4()),first=now,done=False,retry=0)
                    self.rows[fingerprint]=row
                row['seen']=now
                # Foreground delivery only acknowledges ordinary banners.
                # A blocking dialog also gets one independent notification.
                if d.get('banner') or (visible and not dest['important']):row['done']=True
                can_close=bool(dest['system'] and not dest['protected'] and d.get('closable') and d.get('event'))
                if visible:
                    if can_close:row['foreground_event']=d['event']
                    row['close']=(now,d['event']) if can_close else None
                event=dict(dest,route=row['route'],closable=can_close)
                row['target']=dict(event,summary='')
                if row['done']:row.pop('pending',None)
                elif not row.get('pending'):row['pending']=event
                result.append(event)
            while len(self.rows)>64:
                del self.rows[min(self.rows,key=lambda k:self.rows[k]['seen'])]
        return sorted(result,key=lambda item:(not item['protected'],not item['important']))

    def reset(self):
        with self.lock:
            self.rows.clear()
            self.failure=self.next_send=0

    def take_close(self,route,digest):
        # Only a foreground observation can authorize one close on that scanner.
        with self.lock:
            if not digest or digest!=self.digest or digest!=self.web.pair.active_digest():return
            for row in self.rows.values():
                if row['route']!=route:continue
                entry=row.pop('close',None)
                if entry and time.monotonic()-entry[0]<6:return entry[1]

    def target(self,route):
        if not isinstance(route,str):return {}
        with self.lock:
            if self.digest!=self.web.pair.active_digest():return {}
            for row in self.rows.values():
                if row['route']==route and time.monotonic()-row['seen']<600:
                    return row.get('target',{})
        return {}

    def sender(self,stop):
        while not stop.wait(0.4):
            self.send()

    def send(self):
        now=time.monotonic()
        with self.lock:
            if now<self.next_send:return
            digest=self.digest
            ready=[]
            for row in self.rows.values():
                if now-row['seen']>12:row.pop('pending',None)
                event=row.get('pending')
                if event and now>=row['retry'] and now-row['first']>=(0 if event['important'] else 0.8):
                    ready.append(row)
            if not ready:return
            row=min(ready,key=lambda r:(not r['pending']['important'],r['first']))
            event=row['pending']
            self.next_send=now+(0.6 if event['important'] else 2)
        if not self.enabled() or digest!=self.web.pair.active_digest():return
        status=self.web.notify(event['source'],dict(state='需要授权' if event['protected'] else '需要处理' if event['important'] else '有新弹窗',preview=event['summary']),
                               event['route'],popup_owner=digest)
        with self.lock:
            if digest!=self.digest:return
            self.last_status=status
            self.failure=0 if status==200 else status or -1
            if status==200:
                row['done']=True
                row.pop('pending',None)
            else:
                row['retry']=now+10
                if status in (404,410):self.next_send=now+300
