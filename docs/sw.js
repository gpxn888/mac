const routeID = value => typeof value === 'string' && /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(value) ? value : ''
self.addEventListener('install', event => event.waitUntil(self.skipWaiting()))
self.addEventListener('activate', event => event.waitUntil(self.clients.claim()))
self.addEventListener('push', event => {
  let msg = {}
  try { msg = event.data.json() } catch {}
  event.waitUntil(self.registration.showNotification(msg.title || '掌桌提醒', {
    body: msg.body || '有一条新的窗口提醒', icon: './icon.png', data: {route:routeID(msg.route)}
  }))
})
self.addEventListener('notificationclick', event => {
  event.notification.close()
  const id=routeID(event.notification.data?.route)
  event.waitUntil(clients.openWindow(self.registration.scope+'?notice=1'+(id ? '#'+id : '')))
})
