import subprocess as sp,json,ssl,time,urllib.request as u,urllib.error,tempfile,pathlib,plistlib
with tempfile.TemporaryDirectory() as tmp:
 p=pathlib.Path(tmp)/'PalmFixture.app/Contents';(p/'MacOS').mkdir(parents=True)
 (p/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier='test.palm.fixture',CFBundleExecutable='Fixture',CFBundlePackageType='APPL')))
 sp.run(['swiftc','Fixture.swift','-o',p/'MacOS/Fixture'],check=True)
 fixture=sp.Popen([p/'MacOS/Fixture'])
 server=sp.Popen(['python3','server.py','--test'],stdout=sp.PIPE,text=True)
 try:
  origin,code=server.stdout.readline().strip().split('/#')
  token=''
  def req(**q):
   r=u.Request(origin+'/api',json.dumps(dict(id='test.palm.fixture',**q)).encode(),{'Origin':origin,'Content-Type':'application/json','Authorization':'Bearer '+token})
   return json.load(u.urlopen(r,context=ssl._create_unverified_context(),timeout=12))
  time.sleep(.7)
  token=req(code=code)['token']
  try:req(code=code);assert False
  except urllib.error.HTTPError as e:assert e.code==401
  for i in range(12):
   apps=req(cmd='apps')['apps']
   if any(a['id']=='test.palm.fixture' for a in apps):break
   time.sleep(.3)
  assert any(a['id']=='test.palm.fixture' for a in apps)
  print('pair OK',len(apps))
  d=req(cmd='open')
  def find(k,v):return next(r['key'] for r in d['rows'] if r[k]==v)
  d=req(key=find('op','edit'),text='手机输入')
  assert find('value','手机输入')
  def menu(path,**q):return req(cmd='menu',native=True,pid=fixture.pid,path=path,**q)
  path=[next(r['key'] for r in menu([])['commands'] if r['text']=='操作示例')]
  leaf=next(r for r in menu(path)['commands'] if r['text']=='测试回写')
  assert 'error' in menu(path,execute=leaf['key'],title='错误标题')
  assert menu(path,execute=leaf['key'],title=leaf['text']).get('executed')
  time.sleep(.3);d=req(cmd='poll')
  assert find('value','菜单已执行')
  print('menu + stale title OK')
  for choice in ['拒绝','允许']:
   d=req(key=find('label','询问'));time.sleep(.5);d=req(cmd='poll')
   assert d['modal'],d
   alert=req(cmd='alerts');assert any('掌桌测试' in x for x in alert['lines']);k=next(r['key'] for r in alert['buttons'] if r['title']==choice);req(cmd='alerts',alert=k);time.sleep(.5);d=req(cmd='poll')
   assert not d['modal'] and find('value','已'+choice)
   print(choice,'OK')
  assert 'error' in req(cmd='quit',pid=fixture.pid+1)
  assert fixture.poll() is None
  assert req(cmd='quit',pid=fixture.pid)['quitting']
  fixture.wait(timeout=5)
  assert req(cmd='nativeSync')['closed']
  print("quit + stale process guard OK")
 finally:server.terminate();fixture.terminate()
