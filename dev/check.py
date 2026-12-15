exec(open('probe.py').read().split('for id in')[0])
for id in ['com.openai.codex','com.deepseek.dsh','com.anthropic.claudefordesktop','com.yynxxxxx.codexx']:
 t=time.time();d=call(cmd='open',id=id)
 print(id,len(d['rows']),round(time.time()-t,1))
 for i,r in enumerate(d['rows']):
  if r['role'] in ['AXTextArea','AXTextField'] or (i>len(d['rows'])-18 and r['role']=='AXButton') or (i<26 and r['role'] in ['AXGroup','AXRow']):
   print(i,r['role'],r['op'],len(r['value']),r['label'][:18] if r['role'] not in ['AXGroup','AXRow'] else len(r['label']))
