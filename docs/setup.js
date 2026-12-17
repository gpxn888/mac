'use strict'
const byId = id => document.getElementById(id)
const say = text => { byId('status').textContent = text }
let receipt = ''
if (navigator.standalone || matchMedia('(display-mode: standalone)').matches) {
  byId('guide').hidden = true
  if (!('serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window)) {
    say('需要 iOS 16.4 及以上版本，请从主屏幕打开。')
  } else {
    navigator.serviceWorker.register('./sw.js').then(() => navigator.serviceWorker.ready).then(reg => {
      if (!byId('returnApp')?.textContent?.includes('对应窗口')) byId('form').hidden = false
      byId('allow').onclick = async () => {
        const key = byId('key').value.trim()
        if (!/^B[A-Za-z0-9_-]{86}$/.test(key)) return say('请粘贴掌桌后台提醒中的完整绑定码。')
        const bytes = Uint8Array.from(atob(key.replace(/-/g,'+').replace(/_/g,'/')+'='), x => x.charCodeAt(0))
        byId('allow').disabled = true
        try {
          if (await Notification.requestPermission() !== 'granted') return say('请在 iPhone 设置 → 通知 → 掌桌提醒中允许通知。')
          const sub = await reg.pushManager.subscribe({userVisibleOnly:true, applicationServerKey:bytes})
          receipt = 'PalmAlert1:' + JSON.stringify({key,subscription:sub.toJSON()})
          byId('copy').hidden = false
          say('通知授权成功。复制回执后返回掌桌，点「粘贴回执并发送测试通知」。')
        } catch (e) {
          say(e.name === 'InvalidStateError' ? '已绑定另一台 Mac，请移除后重新添加此网页 App。' : '注册未成功，请核对网络和绑定码后重试。')
        } finally { byId('allow').disabled = false }
      }
    }).catch(() => say('无法注册通知服务，请检查网络后重开。'))
  }
}
byId('copy').onclick = async () => {
  try { await navigator.clipboard.writeText(receipt);say('回执已复制。请切回掌桌粘贴。') }
  catch { say('剪贴板写入失败，请允许复制后重试。') }
}

function openNotice() {
  if (new URLSearchParams(location.search).get('notice') !== '1') return
  const id=location.hash.slice(1)
  if (id && !/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(id)) return
  byId('form').hidden=true
  byId('guide').hidden=true
  const button=byId('returnApp')
  button.textContent='打开对应窗口'
  button.href=id ? 'palmdesk://watch/'+id : 'palmdesk://watch'
  say('正在打开掌桌。如果没有跳转，请点下方按钮。')
  history.replaceState(null,'',location.pathname)
  location.href=button.href
}
if (typeof location !== 'undefined') {
  window.addEventListener('hashchange',openNotice)
  openNotice()
}
