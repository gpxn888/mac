"""Optional local CLI hook. Never print or forward a tool's input, output or decision."""
import hashlib
import json
import os
from pathlib import Path
import re
import socket
import sys


def signal(data,target):
    match=re.fullmatch(r'([1-9][0-9]{0,9}):([1-9][0-9]{0,9})',target)
    if not match or not isinstance(data,dict):return
    session=data.get('session_id')
    if not isinstance(session,str) or not session:return
    event=data.get('hook_event_name')
    if event=='UserPromptSubmit':kind='busy'
    elif event=='PermissionRequest':kind='approval'
    elif event=='PreToolUse' and data.get('tool_name') in ('AskUserQuestion','request_user_input'):kind='question'
    elif event=='PostToolUse':kind='busy'
    elif event=='Stop' and not data.get('stop_hook_active'):
        body=data.get('last_assistant_message')
        body=body.rstrip()[-1200:] if isinstance(body,str) else ''
        kind='question' if body.endswith(('?','？')) or any(
            text in body for text in ('需要你回答','等待你的回答','请告诉我','需要你做一步')) else 'done'
    else:return
    pid,window=map(int,match.groups())
    return dict(pid=pid,window=window,kind=kind,session=hashlib.sha256(session.encode()).hexdigest())


def main():
    target=os.environ.get('PALM_WINDOW','')
    if not target:return
    row=signal(json.loads(sys.stdin.buffer.read(2**20)),target)
    if not row:return
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(.4)
        client.connect(str(Path.home()/'.local/share/palmdesk/reconnect.sock'))
        client.sendall(b'hook'+json.dumps(row).encode()+b'\n')
        client.shutdown(socket.SHUT_WR)
        client.recv(4)


if __name__=='__main__':
    try:main()
    except (ValueError,OSError,RecursionError):pass
