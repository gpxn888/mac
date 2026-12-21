"""One authenticated video producer, with independent input and expiring window leases."""
from contextlib import contextmanager
import select
import subprocess as sp
import threading
import time

PROFILES={'direct':(2560,36,6500000),'remote':(2048,30,3200000),'usb':(2880,45,24000000),'lan':(2880,30,14000000),'wan':(1440,24,4000000)}

# Resolution, fps and initial bitrate are negotiated independently of
# window size. Older clients without a quality field retain their profile.
PRESETS={'low':(960,15,950000),'standard':(1280,22,1800000),
         'high':(1920,30,4200000),'retina':(2880,36,9500000)}

def limits_for(q):
    profile=q.get('profile')
    defaults=PROFILES.get(profile,PROFILES['usb'])
    quality=q.get('quality')
    if quality=='auto':
        quality={'remote':'standard','direct':'high'}.get(profile)
    if quality not in PRESETS:return defaults
    edge,fps,rate=PRESETS[quality]
    return edge,min(fps,defaults[1]),rate

def fit_extension(frame,size,ratio):
    # Match the iOS minimum-size correction before preparing the encoder.
    if type(ratio) not in (int,float) or not 0.1<=ratio<=10:return None
    w,h=frame.get('width',0),frame.get('height',0)
    if frame.get('childWindow') or not (w>0 and h>0):return None
    if size[0]+8<w<=1440 and h+12<min(1900,w/ratio):
        return int(w),int(min(1900,w/ratio))
    if h>size[1]+8 and w+12<min(1840,h*ratio):
        return int(min(1840,h*ratio)),int(min(h,1900))
    return None


class LiveHost:
    software_until=0

    def encoder_result(self,args,status):
        if status==9 and '--software' not in args:
            self.software_until=time.monotonic()+60

    minimum=950000
    def __init__(self,lock):
        self.lock=lock
        self.producer=self.display=self.stamp=self.idle=None
        self.pending=None
        self.fast=False
        self.expiry=0
        self.deadline=0
        threading.Thread(target=self.watch,daemon=True).start()

    def watch(self):
        while True:
            time.sleep(1)
            with self.lock:
                if self.pending and time.monotonic()>self.pending[1]:
                    self.cancel_pending()
                if self.idle and time.monotonic()>self.expiry and not self.producer:
                    self.close_idle()
                if self.lease_expired(time.monotonic()) and (self.display or self.producer or self.stamp):
                    self.stop()

    def lease_expired(self,now):
        # A remote RPC alone can take 22s. Only a running, heartbeat-enabled
        # producer gets bounded grace. EOF and explicit exits still release it.
        grace=getattr(self,'video_grace',0) if self.producer else 0
        return now>self.deadline+grace

    def observe(self,d):
        self.deadline=time.monotonic()+12
        if self.stamp!=d.get('stamp'):
            self.end_video()
        self.stamp=d.get('stamp')
        if self.display and self.display.poll() is not None:self.display=None
        if self.display and (d['pid'],d['window'])!=self.target:
            d['childWindow']=True
        d['virtual']=bool(self.display)
        d['layout']=self.layout if self.display else 'original'
        return d

    def cancel_pending(self):
        if self.pending:
            _,_,p=self.pending
            self.pending=None
            p.kill()
            p.wait()
            p.stdout.close()
            if p.stdin:p.stdin.close()

    def end_video(self):
        self.cancel_pending()
        if self.producer:
            self.producer.terminate()
            self.producer=None

    def close_idle(self):
        if self.idle:
            p,self.idle=self.idle,None
            p.stdin.close()
            p.stdout.close()
            try:p.wait(timeout=5)
            except sp.TimeoutExpired:pass

    def standby(self):
        # Empty display only: no capture, window or input. The helper checks
        # main screen geometry and provides a matching headless anchor.
        if self.idle or self.display or self.producer or self.pending or self.stamp:return
        try:
            self.idle=sp.Popen(['./display','--standby'],stdin=sp.PIPE,stdout=sp.PIPE)
            self.expiry=time.monotonic()+25
        except OSError:
            pass

    def renew_standby(self):
        # Visible catalog only. Never create a display or renew control here.
        if self.idle and self.idle.poll() is None:
            self.expiry=max(self.expiry,time.monotonic()+18)

    def park(self):
        # Release input and video before reusing just the empty virtual display.
        self.end_video()
        self.stamp=None
        if self.display and self.fast:
            p=self.display
            try:
                p.stdin.write(b'park\n')
                p.stdin.flush()
                if select.select([p.stdout],[],[],3)[0] and p.stdout.readline()==b'parked\n':
                    self.idle,self.display=p,None
                    self.target=None
                    self.expiry=time.monotonic()+18
                    return
            except OSError:
                pass
        self.stop()

    def stop(self,keep_idle=False):
        if not keep_idle:self.close_idle()
        self.end_video()
        self.stamp=None
        if self.display:
            p,self.display=self.display,None
            p.stdin.close()
            try:p.wait(timeout=5)
            except sp.TimeoutExpired:pass

    def move(self,d,q):
        size=[max(120,min(6000,int(q[k]))) for k in ('fitW','fitH')]
        if self.display and self.display.poll() is None:
            if (d['pid'],d['window'])!=self.target or self.layout!=q.get('layout','virtual'):
                return False
            self.end_video()
            p=self.display
            try:
                p.stdin.write(('%d %d\n'%tuple(size)).encode())
                p.stdin.flush()
                if select.select([p.stdout],[],[],6)[0] and p.stdout.readline().startswith(b'ready '):
                    self.deadline=time.monotonic()+12
                    return True
            except OSError:
                pass
            self.stop()
            return False
        self.fast=q.get('fast') is True and q.get('layout','virtual')=='virtual'
        self.stop(keep_idle=self.fast)
        self.target=(d['pid'],d['window'])
        args=[d[k] for k in ('pid','x','y','width','height')]
        args.extend(size)
        self.layout='local' if q.get('layout')=='local' else 'virtual'
        if self.idle and self.idle.poll() is not None:self.close_idle()
        warming=bool(self.idle and '--standby' in self.idle.args)
        if self.idle:
            p,self.idle=self.idle,None
            try:
                request=[d['pid'],d['window'],*args[1:]]
                p.stdin.write(('next '+' '.join(map(str,request))+'\n').encode())
                p.stdin.flush()
            except OSError:
                try:p.stdin.close()
                except OSError:pass
                p.stdout.close()
                if warming:return self.move(d,q)
                return False
        else:
            mode='phone' if self.fast else self.layout
            p=sp.Popen(['./display']+list(map(str,args))+[mode,str(d['window'])],stdin=sp.PIPE,stdout=sp.PIPE)
        self.display=p
        if select.select([p.stdout],[],[],6)[0] and p.stdout.readline().startswith(b'ready '):
            self.deadline=time.monotonic()+12
            return True
        self.stop()
        if warming and p.returncode==7:return self.move(d,q)
        return False

    def feedback(self, delay):
        p=self.producer
        if not p or not p.stdin or type(delay) is not int or delay<0:
            return
        rate=self.rate
        if delay>240:
            rate=max(self.minimum,rate*65//100)
        elif delay>120:
            rate=max(self.minimum,rate*85//100)
        elif delay<60:
            rate=min(self.ceiling,rate+320000)
        if rate!=self.rate:
            try:
                p.stdin.write(('%d\n'%rate).encode())
                self.rate=rate
            except (OSError,ValueError):
                pass

    def prepared_args(self,d,q):
        if q.get('profile') not in ('lan','usb','remote','direct') or q.get('quality') not in ('auto','low','standard','high','retina'):
            return None
        return self.stream_args(d,dict(profile=q['profile'],quality=q['quality'],
                                       adaptive=True,originalUI=True,heartbeat=True))

    @contextmanager
    def during_layout(self,d,q):
        args=self.prepared_args(d,q) if d else None
        process=None
        if args:
            try:process=self.spawn(args+['--wait-layout'])
            except OSError:pass
        try:
            yield (args,process)
        finally:
            if process and not (self.pending and self.pending[2] is process):
                process.kill()
                process.wait()
                process.stdin.close()
                process.stdout.close()

    def prepare(self,d,q,warm=(None,None)):
        # serve() independently revalidates the live window and stamp.
        self.observe(d)
        args=self.prepared_args(d,q)
        if not args:return d
        self.cancel_pending()
        expected,process=warm
        if args==expected and process and process.poll() is None:
            try:
                process.stdin.write(b'ready\n')
                process.stdin.flush()
                self.pending=(args,time.monotonic()+1.5,process)
                return d
            except OSError:pass
        try:self.pending=(args,time.monotonic()+1.5,self.spawn(args))
        except OSError:pass
        return d

    def stream_args(self,d,q):
        limits=limits_for(q)
        adaptive=q.get('profile') in ('direct','remote') and q.get('adaptive') is True
        args=['./stream',str(d['pid']),str(d['window']),*map(str,limits)]
        if time.monotonic()<self.software_until:args.append('--software')
        if d['pid'] and q.get('originalUI') is True:
            args.append('--app-ui')
        if not d['pid'] and q.get('originalUI') is True and q.get('audio') is True:
            args.append('--audio')
        if q.get('heartbeat') is True:
            args.append('--heartbeat')
        if q.get('quality') in ('low','standard') or (q.get('quality')=='auto' and q.get('profile')=='remote'):
            args.append('--bounded')
        if adaptive:
            args.append('--adaptive')
            if q.get('hevc') is True:args.append('--hevc')
            self.rate=limits[2]
            self.minimum=min(950000,self.rate*3//4)
            self.ceiling=10000000 if q['profile']=='direct' else 5400000
            if 'quality' in q:self.ceiling=self.rate
        return args

    @staticmethod
    def spawn(args):
        return sp.Popen(args,stdout=sp.PIPE,stdin=sp.PIPE if '--adaptive' in args or '--wait-layout' in args else None,bufsize=0)

    def serve(self,h,q,authorize):
        with self.lock:
            d=authorize()
            if not d or not self.stamp or self.stamp!=d.get('stamp') or self.stamp!=q.get('stamp'):
                return h.reply({},409)
            args=self.stream_args(d,q)
            if self.pending and self.pending[0]==args and self.pending[2].poll()==9:
                self.encoder_result(args,9)
                args=self.stream_args(d,q)
            if self.pending and self.pending[0]==args and time.monotonic()<=self.pending[1] and self.pending[2].poll() is None:
                _,_,p=self.pending
                self.pending=None
            else:
                self.cancel_pending()
                p=self.spawn(args)
            if self.producer:self.producer.terminate()
            self.producer=p
            self.video_grace=0
            if q.get('heartbeat') is True:
                self.video_grace=18 if q.get('profile') in ('remote','direct') else 6
        try:
            h.connection.settimeout(5)
            h.send_response(200)
            h.send_header('Content-Type','application/octet-stream')
            h.send_header('Cache-Control','no-store')
            h.send_header('Connection','close')
            h.end_headers()
            while self.producer is p:
                data=p.stdout.read(65536)
                if not data:break
                h.wfile.write(data)
        except OSError:pass
        finally:
            p.terminate()
            status=p.wait()
            p.stdout.close()
            if p.stdin:p.stdin.close()
            with self.lock:
                self.encoder_result(args,status)
                if self.producer is p:self.producer=None
