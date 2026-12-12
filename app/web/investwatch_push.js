'use strict';

self.addEventListener('push', (event) => {
  let message;
  try { message = event.data?.json(); } catch (_) { message = null; }
  const title = typeof message?.title === 'string' ? message.title : 'InvestWatch';
  const body = typeof message?.body === 'string' ? message.body : 'Seu alerta foi disparado.';
  event.waitUntil(self.registration.showNotification(title, {
    body,
    icon: new URL('./icons/Icon-192.png', self.location.href).href,
  }));
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const app = new URL('./', self.location.href).href;
  event.waitUntil((async () => {
    const tabs = await self.clients.matchAll({ includeUncontrolled: true, type: 'window' });
    const existing = tabs.find((tab) => tab.url.startsWith(app));
    if (existing) return existing.focus();
    return self.clients.openWindow(app);
  })());
});
