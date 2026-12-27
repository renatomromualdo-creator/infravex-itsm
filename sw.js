// Infravex ITSM: guarda a tela do app para abrir rápido e sem internet.
// Os dados vêm sempre do Google Drive (não passam pelo cache).
const CACHE = 'infravex-itsm-v1';
const ARQS = ['./', 'index.html', 'manifest.webmanifest', 'icon-192.png', 'icon-512.png'];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(CACHE).then(c => c.addAll(ARQS)).then(() => self.skipWaiting()));
});

self.addEventListener('activate', e => {
  e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim()));
});

self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  // Rede primeiro (pega atualizações); sem internet, usa a cópia guardada.
  e.respondWith(
    fetch(e.request).then(r => {
      const c = r.clone();
      caches.open(CACHE).then(cc => cc.put(e.request, c));
      return r;
    }).catch(() => caches.match(e.request).then(r => r || (u.pathname.includes('/cliente/') ? Response.error() : caches.match('index.html'))))
  );
});
