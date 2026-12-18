"""Opt-in macOS user session startup for the paired PalmDesk host."""
import ipaddress
import os
from pathlib import Path
import plistlib
import socket
import subprocess as sp
import sys
import time

ROOT = Path(__file__).resolve().parent
STATE = Path.home()/'.local/share/palmdesk'
LABEL = 'local.palmdesk.login'
PLIST = Path.home()/'Library/LaunchAgents'/(LABEL+'.plist')
DOMAIN = 'gui/'+str(os.getuid())
JOB = DOMAIN+'/'+LABEL


def definition(relay):
    args = ['/usr/bin/python3', str(ROOT/'login_service.py'), 'start']
    if relay:
        args.append('--relay')
    return dict(Label=LABEL, ProgramArguments=args, WorkingDirectory=str(ROOT),
                LimitLoadToSessionType='Aqua', RunAtLoad=True, ProcessType='Interactive')


def address(interfaces=('en0','en1')):
    for iface in interfaces:
        raw = sp.run(['/usr/sbin/ipconfig','getifaddr',iface],capture_output=True,text=True,timeout=2).stdout.strip()
        try:
            addr = ipaddress.IPv4Address(raw)
        except ValueError:
            continue
        if any(addr in ipaddress.ip_network(net) for net in ('192.168.0.0/16','172.16.0.0/12','10.0.0.0/8','100.64.0.0/10')):
            return raw


def running():
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(2)
        try:
            s.connect(str(STATE/'reconnect.sock'))
        except (FileNotFoundError, ConnectionRefusedError):
            return False
        s.sendall(b'diag')
        return True


def start(relay):
    # Wait for a private network on login. Never start a pairing UI or replace
    # a manually launched service. Explicit Stop stays effective until next login.
    while True:
        if running():
            return
        host = address()
        if host:
            break
        time.sleep(5)
    args = ['./掌桌原生.command','--lan',host,'--ios','--quiet-login']
    if relay and (STATE/'relay-host').is_file():
        if not os.access('./palm-peer',os.X_OK):
            sp.run(['./peer/build.sh','mac'])
        args.append('--relay')
    os.execv(args[0],args)


def configure(enable, relay=False):
    if enable:
        if relay and not (STATE/'relay-host').is_file():
            raise SystemExit('请先配置异地中继，或启用局域网自启。')
        PLIST.parent.mkdir(exist_ok=True,parents=True)
        with PLIST.open('wb') as f:
            plistlib.dump(definition(relay), f)
        PLIST.chmod(0o600)
        sp.run(['launchctl','enable',JOB],check=True)
        if sp.run(['launchctl','print',JOB],stdout=sp.DEVNULL,stderr=sp.DEVNULL).returncode:
            sp.run(['launchctl','bootstrap',DOMAIN,str(PLIST)],check=True)
        elif not running():
            sp.run(['launchctl','kickstart',JOB],check=True)
        print('已启用掌桌登录自启。下次登录时会自动启动'+('局域网和异地服务。' if relay else '局域网服务。'))
    else:
        if sp.run(['launchctl','print',JOB],stdout=sp.DEVNULL,stderr=sp.DEVNULL).returncode==0:
            sp.run(['launchctl','bootout',JOB],check=True)
        PLIST.unlink(missing_ok=True)
        print('已关闭登录自启。手动启动的掌桌服务不受影响。')


if __name__ == '__main__':
    os.chdir(ROOT)
    if sys.argv[1:2]==['start']:
        start('--relay' in sys.argv)
    elif sys.argv[1:2]==['enable']:
        configure(True,'--relay' in sys.argv)
    elif sys.argv[1:]==['disable']:
        configure(False)
    else:
        raise SystemExit('login_service.py enable [--relay] | disable')
