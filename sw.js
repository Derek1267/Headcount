// Headcount service worker: lets it install like an app, open without signal and open fast.
// The page opens from this device straight away, then a newer version (if you pushed one) is
// fetched in the background and the page is told about it.
const CACHE = 'headcount-v20';
const SHELL = ['./', './manifest.webmanifest', './icons/icon-192.png', './icons/favicon.svg', './img/game-day.webp', './vendor/supabase-2.121.0.js',
  './fonts/inter-latin.woff2', './fonts/bricolage-latin.woff2'];
self.addEventListener('install', e => { e.waitUntil(caches.open(CACHE).then(c => c.addAll(SHELL))); self.skipWaiting(); });
self.addEventListener('activate', e => e.waitUntil(
  caches.keys().then(ks => Promise.all(ks.filter(k => k.startsWith('headcount-') && k !== CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim())));

const put = (key, r) => { const copy = r.clone(); return caches.open(CACHE).then(c => c.put(key, copy)); };
const version = r => r.headers.get('etag') || r.headers.get('last-modified');

async function page(e) {
  // only the main page is kept; any other address goes to GitHub, which shows the 404 page
  const u = new URL(e.request.url), root = new URL('./', self.location).pathname;
  if (u.pathname !== root && u.pathname !== root + 'index.html') return fetch(e.request).catch(() => caches.match('./'));
  const have = await caches.match('./');
  // 'no-cache' asks GitHub "has it changed?", which is a tiny answer when it hasn't
  const latest = fetch(e.request.url, { cache: 'no-cache' }).then(async r => {
    if (!r.ok) return r;
    await put('./', r);
    if (have && version(have) && version(r) && version(have) !== version(r)) {
      const c = await self.clients.get(e.resultingClientId || e.clientId);
      if (c) c.postMessage('headcount-new');
    }
    return r;
  });
  if (!have) return latest;
  e.waitUntil(latest.catch(() => {}));
  return have;
}
async function file(e) {
  const have = await caches.match(e.request, { ignoreSearch: true });
  // fonts and the versioned library never change under the same name
  if (have && /\/(fonts|vendor)\//.test(e.request.url)) return have;
  const latest = fetch(e.request).then(async r => { if (r.ok) await put(e.request, r); return r; });
  if (!have) return latest;
  e.waitUntil(latest.catch(() => {}));
  return have;
}
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;   // Supabase goes straight through
  e.respondWith(e.request.mode === 'navigate' ? page(e) : file(e));
});
