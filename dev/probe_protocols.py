"""Check installed CLI protocol capabilities without reading user sessions or sending prompts."""
import json
import os
import select
import shutil
import subprocess
import tempfile
import time
from pathlib import Path


def probe(program):
    binary = shutil.which(program)
    if not binary:
        return {'installed': False}
    with tempfile.TemporaryDirectory() as home:
        env = {'PATH': os.environ['PATH'], 'HOME': home, 'LANG': 'en_US.UTF-8',
               'DSH_HOME': home+'/.dsh', 'CODEX_HOME': home+'/.codex', 'TMPDIR':home}
        for name in ['.dsh','.codex']:
            Path(home, name).mkdir()
        cmd = [binary, 'acp' if program == 'dsh' else 'app-server']
        p = subprocess.Popen(cmd, env=env, cwd=home, stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0)
        buffer = bytearray()
        def send(method, params, seq=None):
            req = dict(jsonrpc='2.0',method=method,params=params)
            if seq is not None:
                req['id'] = seq
            p.stdin.write(json.dumps(req).encode()+b'\n')
            if seq is None:
                return
            end = time.monotonic()+12
            while time.monotonic()<end:
                if b'\n' not in buffer:
                    if not select.select([p.stdout],[],[],.5)[0]:
                        continue
                    chunk = os.read(p.stdout.fileno(),65536)
                    if not chunk:
                        raise EOFError()
                    buffer.extend(chunk)
                    continue
                line,_,rest=buffer.partition(b'\n')
                buffer[:] = rest
                try:
                    msg=json.loads(line)
                except ValueError:
                    continue
                if msg.get('id')==seq:
                    return msg
            raise TimeoutError()
        try:
            client={'name':'palmdesk_probe','version':'0.1.0'}
            if program=='dsh':
                reply=send('initialize',dict(protocolVersion=1,clientCapabilities={},clientInfo=client),1)
                caps=reply.get('result',{}).get('agentCapabilities',{})
                return {'initialize':'result' in reply, 'methods':sorted(caps),
                        'loadSession':caps.get('loadSession',False),
                        'sessions':sorted(caps.get('sessionCapabilities') or {})}
            reply=send('initialize',dict(clientInfo=client),1)
            if 'result' not in reply:
                return {'initialize':False}
            send('initialized',{})
            listing=send('thread/list',{'limit':1},2)
            return {'initialize':True, 'list_ok':'data' in listing.get('result',{})}
        finally:
            p.stdin.close()
            try:
                p.wait(timeout=2)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
            p.stdout.close()


if __name__=='__main__':
    for name in ['dsh','codex']:
        try:
            print(name, probe(name), flush=True)
        except (OSError,EOFError,TimeoutError) as e:
            print(name,type(e).__name__)
