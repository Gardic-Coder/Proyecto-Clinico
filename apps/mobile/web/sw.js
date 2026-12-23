// MedNexo PWA Service Worker — App Shell ONLY (#249).
//
// REGLA DE SEGURIDAD CRÍTICA:
// - Este Service Worker SOLO cachea recursos estáticos del app shell.
// - NUNCA cachea peticiones a `/v1/`, respuestas autenticadas (`Authorization`),
//   peticiones mutadoras (POST/PUT/PATCH/DELETE), ni respuestas con
//   `Cache-Control: no-store` o `private`.
// - Cero PHI en CacheStorage.

const SHELL_CACHE_VERSION = 'mednexo-shell-v1';
const SHELL_ASSETS = [
  './',
  './index.html',
  './manifest.json',
  './favicon.png',
  './icons/Icon-192.png',
  './icons/Icon-512.png',
  './icons/Icon-maskable-192.png',
  './icons/Icon-maskable-512.png',
  './icons/apple-touch-icon.png',
];

function isSensitiveOrApiRequest(request) {
  const url = new URL(request.url);
  if (request.method !== 'GET') return true;
  if (url.origin !== self.location.origin) return true;
  if (url.pathname.startsWith('/v1/') || url.pathname.includes('/api/')) {
    return true;
  }
  if (request.headers && request.headers.has('Authorization')) {
    return true;
  }
  return false;
}

function isCacheableStaticResponse(response) {
  if (!response || !response.ok || response.type !== 'basic') return false;
  const cacheControl = (response.headers.get('Cache-Control') || '').toLowerCase();
  if (cacheControl.includes('no-store') || cacheControl.includes('private')) {
    return false;
  }
  return true;
}

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches
      .open(SHELL_CACHE_VERSION)
      .then((cache) => cache.addAll(SHELL_ASSETS))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) =>
        Promise.all(
          keys
            .filter((key) => key !== SHELL_CACHE_VERSION)
            .map((key) => caches.delete(key))
        )
      )
      .then(() => self.clients.claim())
  );
});

self.addEventListener('message', (event) => {
  const type = event.data && event.data.type;
  if (type === 'SKIP_WAITING') {
    self.skipWaiting();
  } else if (type === 'CLEAR_ALL_CACHES') {
    event.waitUntil(
      caches.keys().then((keys) => Promise.all(keys.map((k) => caches.delete(k))))
    );
  }
});

self.addEventListener('fetch', (event) => {
  const { request } = event;

  // Bypass estricto para API / PHI / peticiones no estáticas.
  if (isSensitiveOrApiRequest(request)) {
    event.respondWith(fetch(request, { cache: 'no-store' }));
    return;
  }

  // Navegación HTML: network-first con respaldo del app shell offline.
  if (request.mode === 'navigate') {
    event.respondWith(
      fetch(request)
        .then((response) => {
          if (isCacheableStaticResponse(response)) {
            const copy = response.clone();
            caches.open(SHELL_CACHE_VERSION).then((c) => c.put('./index.html', copy));
          }
          return response;
        })
        .catch(() => caches.match('./index.html'))
    );
    return;
  }

  // Assets estáticos del shell: stale-while-revalidate seguro.
  event.respondWith(
    caches.match(request).then((cached) => {
      const networkFetch = fetch(request)
        .then((response) => {
          if (isCacheableStaticResponse(response)) {
            const copy = response.clone();
            caches.open(SHELL_CACHE_VERSION).then((c) => c.put(request, copy));
          }
          return response;
        })
        .catch(() => cached);
      return cached || networkFetch;
    })
  );
});
