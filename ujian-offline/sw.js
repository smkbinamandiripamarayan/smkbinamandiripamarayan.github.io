// Naikkan angka V setiap kali index.html atau template-soal.xlsx diubah, agar HP memperbarui cache.
const V = 'ujian-v20', F = ['./', 'index.html', 'manifest.json', 'icon.svg', 'config.js', 'template-soal.xlsx', 'template-siswa.xlsx',
  'https://cdnjs.cloudflare.com/ajax/libs/xlsx/0.18.5/xlsx.full.min.js'];
self.addEventListener('install', e => e.waitUntil(caches.open(V).then(c => Promise.allSettled(F.map(u => c.add(u)))).then(() => self.skipWaiting())));
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(k => Promise.all(k.filter(x => x !== V).map(x => caches.delete(x)))).then(() => self.clients.claim())));
self.addEventListener('fetch', e => {
  if (e.request.method !== 'GET') return;
  const isPage = e.request.mode === 'navigate' || new URL(e.request.url).pathname.endsWith('/index.html') || new URL(e.request.url).pathname.endsWith('/');
  if (isPage) {
    e.respondWith(fetch(e.request).then(response => {
      if (response && response.ok) { const copy = response.clone(); caches.open(V).then(cache => cache.put(e.request, copy)); }
      return response;
    }).catch(() => caches.match(e.request, { ignoreSearch: true }).then(r => r || caches.match('index.html'))));
    return;
  }
  e.respondWith(caches.match(e.request, { ignoreSearch: true }).then(r => r || fetch(e.request)));
});
