// Shell: stale-while-revalidate. /api/stops: same. Live departures always go to the network.
const CACHE = "raincity-v3"; // bump when the shell changes together (index.html + app.js), so it installs as one
const SHELL = ["/", "/style.css", "/app.js", "/icon.svg", "/manifest.webmanifest"];
self.addEventListener("install", (e) => { e.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL))); self.skipWaiting(); });
self.addEventListener("activate", (e) => { e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => k !== CACHE).map((k) => caches.delete(k))))); self.clients.claim(); });
self.addEventListener("fetch", (e) => {
  const u = new URL(e.request.url);
  if (e.request.method !== "GET" || u.origin !== location.origin) return;
  if (u.pathname.startsWith("/api/") && u.pathname !== "/api/stops") return;
  if (u.pathname.startsWith("/privacy")) return; // its own page, not the app shell
  const key = e.request.mode === "navigate" ? "/" : e.request;
  e.respondWith(caches.open(CACHE).then(async (c) => {
    const hit = await c.match(key);
    const net = fetch(e.request).then((r) => { if (r.ok) c.put(key, r.clone()); return r; });
    return hit || net;
  }));
});
