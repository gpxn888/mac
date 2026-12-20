const routeID = value => typeof value === 'string' && /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(value) ? value : ''
// Only cache the public jump page. Routes remain in the URL fragment.
const shell = 'palmdesk-notice-v1'
self.addEventListener('install', event => event.waitUntil((async () => {
  const cache = await caches.open(shell)
  await cache.addAll(['./', './setup.js'])
  await self.skipWaiting()
})()))
self.addEventListener('fetch', event => {
  const scope = self.registration.scope
  const request = event.request
  if (request.method !== 'GET') return
  const key = request.url === scope+'?notice=1' ? scope :
    request.url === scope+'setup.js' ? request.url : null
  if (key) event.respondWith(caches.open(shell).then(cache => cache.match(key))
    .then(hit => hit || fetch(request)).catch(() => fetch(request)))
})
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
