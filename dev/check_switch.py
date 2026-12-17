"""Measure two phone opens and ensure each leave restores the synthetic window."""
import os
from pathlib import Path
import select
import signal
import subprocess as sp
import sys
import threading
import time

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from live_host import LiveHost
from window_check import call

bid='test.palm.text'
host=LiveHost(threading.RLock())
proc=sp.Popen([sys.executable,'dev/check_text.py','--tablet'],start_new_session=True,stdout=sp.PIPE)
try:
    assert proc.stdout.readline().strip()==b'ready'
    for _ in range(20):
        if any(a['id']==bid for a in call('apps')['apps']):break
        time.sleep(.25)
    time.sleep(.4)
    for index in range(2):
        with host.lock:
            start=time.monotonic()
            assert 'error' not in call('open',id=bid,mirror=True,fast=True)
            original=call('live',id=bid)
            host.observe(original)
            assert host.move(original,dict(fitW=500,fitH=880,layout='virtual',fast=True))
            if index==0:display=host.display
            assert display is host.display
            d=call('live',id=bid)
            assert (d['width'],d['height'])==(500,880)
            host.observe(d)
            p=sp.Popen(['./stream',str(d['pid']),str(d['window']),'2880','30','14000000','--app-ui'],stdout=sp.PIPE)
            try:
                assert select.select([p.stdout],[],[],6)[0] and len(p.stdout.read(16))==16
                first=time.monotonic()-start
            finally:
                p.terminate();p.wait()
            start=time.monotonic()
            host.park()
            assert host.stamp is None and host.display is None and host.idle is display
            assert call('live',id=bid)['stamp']==original['stamp']
            print('open',index+1,'first packet',round(first,3),'restore',round(time.monotonic()-start,3))
    host.expiry=0
    display.wait(timeout=6)
    assert call('live',id=bid)['stamp']==original['stamp']
    print('Idle display expired and original geometry retained')
finally:
    with host.lock:host.stop()
    if proc.poll() is None:os.killpg(proc.pid,signal.SIGTERM)
    proc.wait()
