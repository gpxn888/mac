"""Short-lived, pairing-scoped popup routes. No window text is persisted."""
import hashlib
import json
import threading
import time
import uuid


def presentation(d):
    protected = bool(d.get('protected'))
    buttons = [b.get('title') for b in d.get('buttons',[]) if b.get('title')]
    lines = [s.strip() for s in d.get('lines',[]) if s.strip()]
    # Emoji grids, input-source palettes and open/save sidebars are not alerts.
    if d.get('banner') and any('掌桌提醒' in s for s in [d.get('title','')]+lines):
        return None  # Never push a mirrored copy of our own notification.
    if not (protected or d.get('banner')):
        if not buttons and (not d.get('modal') or len(lines)>5):
            return None
        if len(lines)>8 and sum(len(s)<12 for s in lines)>len(lines)*0.7:
            return None
    source = d.get('source') or 'Mac'
    title = (d.get('title') or '').strip()
    pieces = ([title] if title and title!=source else [])+lines
    summary = ' · '.join(dict.fromkeys(pieces))[:160] or '请查看原窗口'
    if protected:
        summary = '请在 Mac 上完成安全验证'
    return dict(id=d['id'],pid=d['pid'],window=d.get('targetWindow',d.get('window',0)),source=source,
                summary=summary,system=bool(d.get('system')),protected=protected)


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
        return bool(config.get('subscription') and config.get('popups'))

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
                if visible:row['done']=True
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
        return result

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
            for row in self.rows.values():
                if now-row['seen']>12:row.pop('pending',None)
                if row.get('pending') and now>=row['retry'] and now-row['first']>=0.8:
                    event=row['pending']
                    break
            else:return
            self.next_send=now+2
        if not self.enabled() or digest!=self.web.pair.active_digest():return
        status=self.web.notify(event['source'],dict(state='有新弹窗',preview=event['summary']),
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
