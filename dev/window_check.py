import subprocess,json,time,collections,sys,os
ids=dict(d='com.deepseek.dsh',g='com.openai.codex',c='io.github.lee-xeo.claude-cage',w='com.tencent.xinWeChat',s='com.apple.systempreferences',e='com.citrolabs.ego.lite')
proc=None
def call(cmd,**kw):
 global proc
 if proc is None:proc=subprocess.Popen(['./bridge'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
 proc.stdin.write(json.dumps(dict(cmd=cmd,native=True,**kw))+'\n');proc.stdin.flush()
 return json.loads(proc.stdout.readline())
def probe(tag):
 aid=ids[tag]
 a=call('open',id=aid);time.sleep(.6)
 t=time.monotonic();d=call('poll',id=aid)
 print(tag,d.get('error',''),d.get('width'),d.get('height'),d.get('modal'),d.get('limited'),round(time.monotonic()-t,2),collections.Counter(r['role'][2:] for r in d.get('rows',[])),flush=True)
 if os.getenv('CHECKDIR'):
  with open(os.environ['CHECKDIR']+'/'+tag+'.json','w') as f:json.dump(d,f)
 return d
if __name__=='__main__':
 apps=call('apps')['apps'];print([(i,a['running'])for i in ids for a in apps if a['id']==ids[i]])
 for tag in sys.argv[1]:probe(tag)
