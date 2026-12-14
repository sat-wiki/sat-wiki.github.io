/* Service worker for sat-wiki.github.io
   A page navigation always goes to the network with the HTTP cache bypassed,
   so a freshly published build appears on the next ordinary reload and nobody
   has to press F5 or empty the browser cache. Cached copies exist only to keep
   the site readable offline and to serve static files without a round trip.
   Bump CACHE_NAME whenever the strategy itself changes. */
const CACHE_NAME = 'satwiki-v1';
const OFFLINE_URL = '/404.html';
const STALE_WHILE_REVALIDATE = ['/css/', '/js/', '/lib/', '/fonts/', '/img/'];

self.addEventListener('install', (event) => {
  self.skipWaiting();
  event.waitUntil(
    caches
      .open(CACHE_NAME)
      .then((cache) => cache.addAll(['/', OFFLINE_URL]))
      .catch(() => {})
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    (async () => {
      const keys = await caches.keys();
      await Promise.all(keys.filter((key) => key !== CACHE_NAME).map((key) => caches.delete(key)));
      await self.clients.claim();
    })()
  );
});

async function networkFirst(request) {
  const cache = await caches.open(CACHE_NAME);
  try {
    const fresh = await fetch(request, { cache: 'no-store' });
    if (fresh && fresh.ok) {
      cache.put(request, fresh.clone());
    }
    return fresh;
  } catch (error) {
    const cached = await cache.match(request);
    if (cached) {
      return cached;
    }
    const offline = await cache.match(OFFLINE_URL);
    return offline || Response.error();
  }
}

async function staleWhileRevalidate(request) {
  const cache = await caches.open(CACHE_NAME);
  const cached = await cache.match(request);
  const network = fetch(request).then((fresh) => {
    if (fresh && fresh.ok) {
      cache.put(request, fresh.clone());
    }
    return fresh;
  });
  return cached || network;
}

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET') {
    return;
  }
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) {
    return;
  }

  if (request.mode === 'navigate') {
    event.respondWith(networkFirst(request));
    return;
  }

  /* The search index is small and changes with every publish, so it is fetched
     fresh first and only falls back to the cached copy. */
  if (url.pathname === '/index.json' || url.pathname === '/index.xml') {
    event.respondWith(networkFirst(request));
    return;
  }

  if (STALE_WHILE_REVALIDATE.some((prefix) => url.pathname.startsWith(prefix))) {
    event.respondWith(staleWhileRevalidate(request));
    return;
  }

  event.respondWith(networkFirst(request));
});