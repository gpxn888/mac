self.addEventListener('push', event => {
  let msg = {}
  try { msg = event.data.json() } catch {}
  event.waitUntil(self.registration.showNotification(msg.title || '掌桌提醒', {
    body: msg.body || '有一条新的窗口提醒', icon: './icon.png'
  }))
})
self.addEventListener('notificationclick', event => {
  event.notification.close()
  event.waitUntil(clients.openWindow(self.registration.scope+'?notice=1'))
})
