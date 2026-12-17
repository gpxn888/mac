"""Exchange opaque bytes through two local WebRTC processes. No VPS or desktop access."""
import json, os, select, socket, subprocess, sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from peer_link import Peer

def receive():
    assert select.select([client.stdout],[],[],10)[0]
    return json.loads(client.stdout.readline())

with socket.socket() as target:
    target.bind(('127.0.0.1',0))
    target.listen()
    target.settimeout(6)
    server=Peer('127.0.0.1',target.getsockname()[1])
    client=subprocess.Popen(['./palm-peer'],stdin=subprocess.PIPE,stdout=subprocess.PIPE)
    try:
        client.stdin.write(b'{}\n')
        client.stdin.flush()
        answer=server.answer(receive())['answer']
        client.stdin.write(json.dumps(answer).encode()+b'\n')
        client.stdin.flush()
        port=receive()
        for n in (32, 512000):
            with socket.create_connection(('127.0.0.1',port),timeout=8) as c, target.accept()[0] as t:
                t.settimeout(8)
                block=os.urandom(n)
                t.sendall(block)
                assert c.makefile('rb').read(n)==block
                c.sendall(block[:32])
                assert t.makefile('rb').read(32)==block[:32]
                print('WebRTC duplex OK',n)
    finally:
        client.terminate()
        client.wait()
        server.stop()
