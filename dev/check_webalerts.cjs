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
  runInNewContext(readFileSync('docs/sw.js','utf8'),{self})
  events.push({data:{json:()=>({title:'掌桌',body:'测试确认？'})},waitUntil(){}})
  assert.equal(notification.body,'测试确认？')
  console.log('Web Push binding key, copy and notification rendering passed')
}
check().catch(e=>{console.error(e);process.exitCode=1})
