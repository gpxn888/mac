"""Local menu bar controls. No pairing data crosses the status interface."""
import json, os, plistlib, socket, sys, time
from pathlib import Path
from login_service import STATE, PLIST, address
from cable import devices

def control(command):
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(2)
        try:s.connect(str(STATE/'reconnect.sock'))
        except (ConnectionRefusedError,FileNotFoundError):return None
        s.sendall(command)
        return s.recv(65536)

def starts_this_app():
    try:
        args=plistlib.loads(PLIST.read_bytes()).get("ProgramArguments",[])
        return str(Path(__file__).resolve().parents[3]) in args
    except (OSError,ValueError,plistlib.InvalidFileException):
        return False

def status():
    log=control(b'diag')
    rows=json.loads(log) if log else []
    try:usb='USB 已识别' if devices() else 'USB 未识别'
    except OSError:usb='USB 服务不可用'
    routes={'lan-authenticated':'局域网','usb-authenticated':'USB','authenticated':'中继','answer':'P2P 协商'}
    line=next((routes[r['stage']] for r in reversed(rows) if r['stage'] in routes),'暂无')
    detail=usb+'   ·   最近连接 '+line
    if any(r.get('stage')=='monitoring' for r in rows):
        snapshot=next((r for r in rows if r.get('stage')=='monitoring'),{})
        detail+='\n关注 '+str(snapshot.get('count',0))+' 个窗口   ·   '+('网页弹窗提醒已开' if snapshot.get('web') else '网页弹窗提醒已关')
    print(json.dumps(dict(online=log is not None,login=starts_this_app(),detail=detail)))

def launch(enable):
    if not enable:
        PLIST.unlink(missing_ok=True)
        return
    app=Path(__file__).resolve().parents[3]
    assert app.suffix=='.app'
    PLIST.parent.mkdir(exist_ok=True,parents=True)
    row=dict(Label='local.palmdesk.login',RunAtLoad=True,LimitLoadToSessionType='Aqua',
             ProgramArguments=['/usr/bin/open','-g',str(app),'--args','--login'])
    tmp=PLIST.with_suffix('.new')
    tmp.write_bytes(plistlib.dumps(row))
    tmp.chmod(0o600)
    tmp.replace(PLIST)

def main(cmd):
    if cmd=='status':status()
    elif cmd in ('enable','disable'):launch(cmd=='enable')
    elif cmd in ('restart','stop'):
        control(b'stop')
        for _ in range(100):
            if not (STATE/'reconnect.sock').exists():return
            time.sleep(.1)
        raise TimeoutError()
    elif cmd=='start':
        while True:
            if control(b'diag') is not None:return
            host=address()
            if host:break
            time.sleep(4)
        args=['/usr/bin/python3','-B','server.py','--native','--lan',host,'--ios','--quiet-login']
        if (STATE/'relay-host').is_file():args.append('--relay')
        os.execv(args[0],args)

if __name__=='__main__':main(sys.argv[1])
