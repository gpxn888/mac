// No real user subscription is created and no requests leave this process.
const {strict: assert} = require('node:assert')
const {readFileSync} = require('node:fs')
const {execFileSync} = require('node:child_process')
const {runInNewContext} = require('node:vm')

async function check() {
  const key = JSON.parse(execFileSync('./palm-webpush',['init'])).public
  let output, notification
  const ui = {}
  const document = { getElementById(id) { return ui[id] ??= {} } }
  const subscription = {endpoint:'https://web.push.apple.com/sample-only'}
  const registration = {pushManager:{async subscribe(options){
    assert.equal(Buffer.from(options.applicationServerKey).toString('base64url'),key)
    assert.equal(options.userVisibleOnly,true)
    return {toJSON:()=>subscription}
  }}}
  const navigator = {standalone:true,clipboard:{async writeText(text){output=text}},
    serviceWorker:{register:async()=>{},ready:Promise.resolve(registration)}}
  const Notification = {requestPermission:async()=>'granted'}
  runInNewContext(readFileSync('docs/setup.js','utf8'),{
    atob,navigator,document,Notification,window:{PushManager:{},Notification}
  })
  await new Promise(setImmediate)
  document.getElementById('key').value = 'invalid'
  await ui.allow.onclick()
  assert.match(ui.status.textContent,/完整绑定码/)
  ui.key.value = key
  await ui.allow.onclick()
  await ui.copy.onclick()
  assert.equal(output,'PalmAlert1:'+JSON.stringify({key,subscription}))
  const events={}
  const self={addEventListener:(name,listener)=>events[name]=listener,
    registration:{showNotification(title,opts){notification={title,...opts}}}}
  let target
  self.registration.scope='https://example.org/mac/'
  const clients={async openWindow(url){target=url}}
  let cached, install
  const caches={async open(){return {async addAll(paths){cached=Array.from(paths)},async match(key){return key}}}}
  self.skipWaiting=async()=>{}
  runInNewContext(readFileSync('docs/sw.js','utf8'),{self,clients,caches})
  events.install({waitUntil(p){install=p}})
  await install
  assert.deepEqual(cached,['./','./setup.js'])
  for (const [method,path,expected] of [['GET','?notice=1',''],['GET','setup.js','setup.js'],
      ['GET','?notice=1&data=private',null],['POST','?notice=1',null],['GET','other',null]]) {
    let result=null
    events.fetch({request:{method,url:self.registration.scope+path},respondWith(p){result=p}})
    assert.equal(await result,expected===null?null:self.registration.scope+expected)
  }
  events.push({data:{json:()=>({title:'掌桌',body:'测试确认？'})},waitUntil(){}})
  assert.equal(notification.body,'测试确认？')
  const route='01234567-1234-4321-ABCD-0123456789ab'
  for (const input of [route,'bad://host',null]) {
    events.push({data:{json:()=>({route:input})},waitUntil(){}})
    events.notificationclick({notification:{...notification,close(){}},waitUntil(){}})
    assert.equal(target,self.registration.scope+'?notice=1'+(input===route?'#'+route:''))
  }
  const location={search:'?notice=1',hash:'#'+route,pathname:'/mac/'}
  runInNewContext(readFileSync('docs/setup.js','utf8'),{document,navigator,Notification,
    window:{PushManager:{},Notification,addEventListener(){}},location,history:{replaceState(){}},URLSearchParams})
  assert.equal(location.href,'palmdesk://watch/'+route)
  assert.equal(ui.returnApp.href,location.href)
  console.log('Web Push binding key, copy and notification rendering passed')
}
check().catch(e=>{console.error(e);process.exitCode=1})
