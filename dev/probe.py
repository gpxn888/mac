import subprocess as sp,json,collections,time
w=sp.Popen(['./bridge'],stdin=sp.PIPE,stdout=sp.PIPE,text=True)
def call(**kw):
 w.stdin.write(json.dumps(kw)+'\n');w.stdin.flush();return json.loads(w.stdout.readline())
call(cmd='apps')
for id in ['com.anthropic.claudefordesktop','com.deepseek.dsh','com.yynxxxxx.codexx','com.openai.codex']:
 d=call(id=id,cmd='open');time.sleep(2);d=call(id=id,cmd='poll')
 print(id,d.get('error'),d.get('limited'),d.get('modal'),collections.Counter((x['role'],x['op']) for x in d.get('rows',[])),flush=True)
