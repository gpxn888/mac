"""Run the Swift transport against an isolated copy of the native server."""
import os, socket, tempfile, time, subprocess as sp, sys
from pathlib import Path

with tempfile.TemporaryDirectory() as tmp:
    base=Path(tmp)
    for name in ('connection_health.py','stream','watcher','live_host.py','transfers.py','relay.py','native_view.py','ios_pair.py','ios_push.py','popup_alerts.py','web_push.py','peer_link.py','palm-peer'):
        (base/name).symlink_to(Path(name).resolve())
    # The user's running host may already own the production display identity.
    # Keep the test screen and its geometry separate from that host.
    display=Path('Display.m').read_text().replace('@(107+anchor)','@(117+anchor)').replace('@(73707+anchor)','@(73717+anchor)')
    (base/'Display.m').write_text(display)
    sp.run(['clang','-fobjc-arc','-framework','Cocoa','-framework','ApplicationServices',
            base/'Display.m','-o',base/'display'],check=True)
    if os.getenv("PALM_STEADY"):
        # Suppress new encoded frames after the first keyframe in the test
        # process. Mouse movement and blinking carets must not mask idle timeouts.
        stream=Path('Stream.swift').read_text().replace(' sendRecord(header+bytes)',' if lastPacket==0{sendRecord(header+bytes)}')
        (base/'stream').unlink()
        (base/'Stream.swift').write_text(stream)
        sp.run(['swiftc',base/'Stream.swift','-o',base/'stream'],check=True)
    # Only the transfer API uses this private board. Normal remote Cmd-C
    # still needs to share a pasteboard with the disposable text app.
    bridge=Path('Bridge.swift').read_text().replace('a.bundleIdentifier=="io.github.lee-xeo.claude-cage"', 'a.bundleIdentifier=="test.palm.text"')
    key='func transferBoard()->NSPasteboard{NSPasteboard.general}'
    assert key in bridge
    name='PalmTest-'+base.name
    board='NSPasteboard(name:NSPasteboard.Name("'+name+'"))'
    (base/'Bridge.swift').write_text(bridge.replace(key,key.replace('NSPasteboard.general',board)))
    sp.run(['swiftc','-suppress-warnings',base/'Bridge.swift','-o',base/'bridge'],check=True)
    # Exercise the actual iOS sender without SwiftUI/UIKit presentation.
    transfer=Path('ios/Transfer.swift').read_text()
    (base/'Sender.swift').write_text('import Foundation\nimport CryptoKit\nimport Combine\n'+
        transfer[transfer.index('struct Receipt'):transfer.index('    func start(')]+
        transfer[transfer.index('    func send('):transfer.index('    func toMac(')]+'}\n')
    # No user grant, no SSH, no QR UI. Separate loopback-only test listeners.
    server=Path('server.py').read_text().replace("if lan:\n addr=", "if False:\n addr=",1)
    server=server.replace('port=18995','port=19995').replace('18996','19996')
    server=server.replace("Path.home()/'Downloads'/'掌桌接收'",f"Path({tmp!r})/'掌桌接收'")
    server=server.replace("Path.home()/'Library'/'Application Support'/'PalmDesk'/'掌桌接收'",f"Path({tmp!r})/'fallback'/'掌桌接收'")
    denied='--deny-downloads' in sys.argv
    if denied:
        (base/'掌桌接收').mkdir(mode=0o500)
    # Simulate the second paired device on the loopback-only disposable host.
    server=server.replace("  iphone=IOSPair(state,pin)", "  grant='fixture-android';grant_end=time.monotonic()+120\n  iphone=IOSPair(state,pin)")
    flags=[]
    routes='--routes' in sys.argv
    if routes:
        assert '--rtc' in sys.argv
        flags+=['-D','ROUTES']
    if '--rtc' in sys.argv:
        server=server.replace('  iphone=IOSPair(state,pin)', '''  iphone=IOSPair(state,pin)
  from peer_link import Peer
  peer=Peer('127.0.0.1',19996)
  network['remote']='127.0.0.1' ''')
        sp.run(['go','build','-tags','palmios','-buildmode=c-archive','-o',base/'rtc.a','.'],cwd='peer',check=True)
        flags+=['-D','RTC','ios/Direct.swift','-import-objc-header',base/'rtc.h',base/'rtc.a','-framework','Security','-framework','CoreFoundation','-framework','SystemConfiguration']
    if os.getenv('PALM_PROFILE'):
        # Isolated timing only. Never log a window identifier or request body.
        server=server.replace("    res=rpc(q)","""    mark=time.monotonic()
    res=rpc(q)
    if cmd=='open':print('Stage activate',round((time.monotonic()-mark)*1000),flush=True)""")
        server=server.replace("     first=rpc(probe)\n     size=", """     first=rpc(probe)
     mark=time.monotonic()
     size=""").replace("      if 'stamp' in first:res['initial']", """      print('Stage fit',round((time.monotonic()-mark)*1000),flush=True)
      if 'stamp' in first:res['initial']""")
        module=base/'live_host.py'
        content=module.read_text()
        module.unlink()
        content=content.replace("        expected,process=warm","        self.prepared_at=time.monotonic()\n        expected,process=warm")
        content=content.replace("            while self.producer is p:","""            header=0
            prepared_at=getattr(self,'prepared_at',None)
            self.prepared_at=None
            while self.producer is p:""").replace("                h.wfile.write(data)","""                header+=len(data)
                if prepared_at and header>8:
                    print('Stage after layout to encoded data',round((time.monotonic()-prepared_at)*1000),flush=True)
                    prepared_at=None
                h.wfile.write(data)""")
        module.write_text(content)
    if os.getenv('PALM_WATCH_RESTART'):
        # Exit once between accepting a monitor request and returning its result.
        server=server.replace("   try:\n    observer.stdin.write", """   if not (state/'watch-restarted').exists():
    (state/'watch-restarted').touch()
    observer.kill();observer.wait()
   try:
    observer.stdin.write""")
    (base/'server.py').write_text(server)
    (base/'Link.swift').write_text(Path('ios/Link.swift').read_text().replace('18996','19996').replace('18995','19995'))
    (base/'Video.swift').write_text(Path('ios/Video.swift').read_text()+'\nextension DecoderH264 {var testFormat:CMVideoFormatDescription? {format}}\n')
    sp.run(['swiftc',*flags,'ios/Quality.swift','ios/Attachment.swift',base/'Link.swift',base/'Video.swift',base/'Sender.swift','dev/CheckIOS.swift','-o',base/'check'],check=True)
    service=sp.Popen([sys.executable,base/'server.py','--native','--lan','127.0.0.1','--ios','--quiet-login'],env=dict(os.environ,HOME=tmp))
    only="--transfers-only" in sys.argv
    fixture=None if only else sp.Popen([sys.executable,'dev/check_text.py','--tablet'],stdout=sp.PIPE,start_new_session=True,env=dict(os.environ,PALM_TEST_BOARD=name,PALM_TEST_RECEIPT=str(base/'image-pasted')))
    try:
        if fixture:assert fixture.stdout.readline().strip()==b'ready'
        path=str(base/'.local/share/palmdesk/reconnect.sock')
        for _ in range(100):
            if Path(path).exists():break
            time.sleep(.05)
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(path);s.sendall(b'ios!');invite=s.recv(1024)
        if routes:
            # Replace only the physical mux. Use the real Mac Cable, Swift
            # transport, Go listeners and disposable pinned loopback host.
            sys.path.insert(0,str(Path.cwd()))
            import cable
            cable.devices=lambda:[1]
            cable.mux=lambda *args,**kwargs:(socket.create_connection(('127.0.0.1',48996),timeout=1),{})
            from unittest.mock import Mock
            usb=cable.Cable(Mock(),19996,events=False)
            import json
            from lan_listener import alias
            label=alias(json.loads(invite)['pin'])
            ad=sp.Popen(['/usr/bin/dns-sd','-P',label,'_palmdesk._tcp','local',
                         '19996',label+'.local','127.0.0.1'],stdout=sp.DEVNULL)
            time.sleep(1)
        time.sleep(.8)
        sp.run([base/'check']+(['--transfers-only'] if only else [base/'image-pasted']),input=invite+b'\n',check=True,timeout=120,env=dict(os.environ,PALM_TEST_BOARD=name))
        if fixture:assert (base/'image-pasted').read_text()=='image'
        assert ((base/'fallback' if denied else base)/'掌桌接收'/'test.bin').read_bytes()==bytes([255])*260000
    finally:
        if routes and 'ad' in locals():ad.terminate();ad.wait()
        if routes and 'usb' in locals():usb.closed.set()
        import signal
        if fixture:
            if fixture.poll() is None:os.killpg(fixture.pid,signal.SIGTERM)
            fixture.wait()
        if service.poll() is None:
            with socket.socket(socket.AF_UNIX) as s:
                s.connect(path);s.sendall(b'stop');s.recv(128)
        service.wait(timeout=6)
