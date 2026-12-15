exec(open('probe.py').read().split('for id in')[0])
for id in ['com.deepseek.dsh','com.openai.codex']:
 def field(d):return next((r for r in d.get('rows',[]) if r['role']=='AXTextArea'),{})
 r=field(call(cmd='open',id=id))
 print(id,r.get('op'),len(r.get('value','')))
 if not r or r['value'].strip() not in ['','PalmDeskTrial']:continue
 for text in ['PalmDeskTrial','']:
  d=call(cmd='action',id=id,before=r['value'],key=r['key'],text=text)
  time.sleep(.4);r=field(call(cmd='poll',id=id))
  print(d.get('error'),r.get('value','').strip()==text,len(r.get('value','')))
  if r.get('value','').strip()!='PalmDeskTrial':break
