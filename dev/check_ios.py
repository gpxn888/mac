"""Run the Swift transport against an isolated copy of the native server."""
import os, socket, tempfile, time, subprocess as sp, sys
from pathlib import Path

with tempfile.TemporaryDirectory() as tmp:
    base=Path(tmp)
    for name in ('bridge','display','stream','watcher','live_host.py','relay.py','native_view.py','ios_pair.py','ios_push.py','web_push.py','peer_link.py','palm-peer'):
        (base/name).symlink_to(Path(name).resolve())
    # No user grant, no SSH, no QR UI. Separate loopback-only test listeners.
    server=Path('server.py').read_text().replace("if lan:\n addr=", "if False:\n addr=",1)
    server=server.replace("if ios_mode:sp.Popen([sys.executable,'ios_pair.py'])","")
    server=server.replace('port=18995','port=19995').replace('18996','19996')
    # Simulate the second paired device on the loopback-only disposable host.
    server=server.replace("  iphone=IOSPair(state,pin)", "  grant='fixture-android';grant_end=time.monotonic()+120\n  iphone=IOSPair(state,pin)")
    flags=[]
    if '--rtc' in sys.argv:
        server=server.replace('  iphone=IOSPair(state,pin)', '''  iphone=IOSPair(state,pin)
  from peer_link import Peer
  peer=Peer('127.0.0.1',19996)
  network['remote']='127.0.0.1' ''')
        sp.run(['go','build','-tags','palmios','-buildmode=c-archive','-o',base/'rtc.a','.'],cwd='peer',check=True)
        flags=['-D','RTC','ios/Direct.swift','-import-objc-header',base/'rtc.h',base/'rtc.a','-framework','Security','-framework','CoreFoundation','-framework','SystemConfiguration']
    (base/'server.py').write_text(server)
    (base/'Link.swift').write_text(Path('ios/Link.swift').read_text().replace('18996','19996').replace('18995','19995'))
    (base/'Video.swift').write_text(Path('ios/Video.swift').read_text()+'\nextension DecoderH264 {var testFormat:CMVideoFormatDescription? {format}}\n')
    sp.run(['swiftc',*flags,base/'Link.swift',base/'Video.swift','dev/CheckIOS.swift','-o',base/'check'],check=True)
    service=sp.Popen([sys.executable,base/'server.py','--native','--lan','127.0.0.1','--ios'],env=dict(os.environ,HOME=tmp))
    fixture=sp.Popen([sys.executable,'dev/check_text.py','--tablet'],stdout=sp.PIPE,start_new_session=True)
    try:
        assert fixture.stdout.readline().strip()==b'ready'
        path=str(base/'.local/share/palmdesk/reconnect.sock')
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(path);s.sendall(b'ios!');invite=s.recv(1024)
        time.sleep(.8)
        sp.run([base/'check'],input=invite+b'\n',check=True,timeout=55)
    finally:
        import signal
        if fixture.poll() is None:os.killpg(fixture.pid,signal.SIGTERM)
        fixture.wait()
        if service.poll() is None:
            with socket.socket(socket.AF_UNIX) as s:
                s.connect(path);s.sendall(b'stop');s.recv(128)
        service.wait(timeout=6)
