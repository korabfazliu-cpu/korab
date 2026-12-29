// Wonder Club service worker: only push notifications (no caching, so the app is always the latest version).
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('push', e => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) { d = { title: 'Wonder Club', body: e.data ? e.data.text() : '' }; }
  e.waitUntil(self.registration.showNotification(d.title || 'Wonder Club', {
    body: d.body || '', icon: '/icon-192.png', badge: '/icon-192.png', tag: 'wc-' + Date.now(), data: { url: d.url || '/' }
  }));
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  const url = (e.notification.data && e.notification.data.url) || '/';
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(list => {
    for (const c of list) if (new URL(c.url).pathname === '/' && 'focus' in c) { c.postMessage({ wc: 'notes' }); return c.focus(); }
    return self.clients.openWindow(url + '#notes');
  }));
});
