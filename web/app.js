// Raincity Transit web app. No framework: state → HTML strings.
const $ = (s) => document.querySelector(s);
const content = $("#content");
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const store = {
  get(k) { try { return JSON.parse(localStorage.getItem(k)); } catch { return null; } },
  set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch {} },
};

const LEGAL = "Route and arrival data used in this product or service is provided by permission of TransLink.";
const DOWNTOWN = [-123.1207, 49.2827];
const RAIL = { "Expo Line": "Expo", "Millennium Line": "Millennium", "Canada Line": "Canada" };
const LIVE_SVG = '<svg class="livemark" viewBox="0 0 16 16" aria-label="live"><path d="M4.5 11.5a5 5 0 0 1 0-7M11.5 4.5a5 5 0 0 1 0 7"/><circle cx="8" cy="8" r="1.2" fill="currentColor" stroke="none"/></svg>';

const S = {
  loc: null,            // [lon, lat]
  locState: "asking",   // asking | ok | denied | unavailable
  nearby: store.get("nearby"),
  nearbyFresh: false,
  stop: null,
  results: null,
  query: "",
  skew: 0,              // server now − device now, seconds
  fetchedAt: 0,
};

// ---------- data ----------

async function api(path) {
  const r = await fetch(path, { headers: { accept: "application/json" } });
  if (!r.ok) throw new Error(r.status);
  const j = await r.json();
  if (j.now) { S.skew = j.now - Date.now() / 1000; S.fetchedAt = Date.now(); }
  return j;
}

let nearbyAt = null;
async function loadNearby() {
  if (!S.loc) return;
  const [lon, lat] = S.loc;
  try {
    const j = await api(`/api/nearby?lat=${lat.toFixed(5)}&lon=${lon.toFixed(5)}`);
    S.nearby = j; S.nearbyFresh = true; nearbyAt = S.loc;
    store.set("nearby", j);
    if (route().view === "nearby") render();
    mapNearby();
  } catch { if (route().view === "nearby") render(); }
}

async function loadStop(id) {
  try {
    const j = await api(`/api/stops/${encodeURIComponent(id)}`);
    if (route().id !== id) return;
    S.stop = { ...j, req: id }; render(); mapFocus(j.stop);
  } catch { S.stop = { error: true, req: id }; render(); }
}

let searchSeq = 0;
async function search(q) {
  const seq = ++searchSeq;
  if (!q.trim()) { S.results = null; render(); return; }
  const loc = S.loc ? `&lat=${S.loc[1].toFixed(4)}&lon=${S.loc[0].toFixed(4)}` : "";
  try {
    const j = await api(`/api/search?q=${encodeURIComponent(q)}${loc}`);
    if (seq === searchSeq) { S.results = j.stops; render(); }
  } catch {}
}

function distM(a, b) {
  const x = (b[0] - a[0]) * Math.PI / 180 * Math.cos((a[1] + b[1]) / 2 * Math.PI / 180);
  const y = (b[1] - a[1]) * Math.PI / 180;
  return Math.hypot(x, y) * 6371000;
}

function startLocation() {
  // ?at=lat,lon pins the location (screenshots, sharing a spot).
  const at = new URLSearchParams(location.search).get("at")?.split(",").map(Number);
  if (at?.length === 2 && at.every(Number.isFinite)) { S.loc = [at[1], at[0]]; S.locState = "ok"; loadNearby(); return; }
  if (!("geolocation" in navigator)) { S.locState = "unavailable"; render(); return; }
  navigator.geolocation.watchPosition(
    (p) => {
      const loc = [p.coords.longitude, p.coords.latitude];
      const moved = !nearbyAt || distM(nearbyAt, loc) > 75;
      S.loc = loc; S.locState = "ok"; mapMe();
      if (moved) loadNearby();
    },
    (e) => {
      S.locState = e.code === 1 ? "denied" : "unavailable";
      if (route().view === "nearby" && !S.nearby) go("/map", true); else render();
    },
    { enableHighAccuracy: true, maximumAge: 30000, timeout: 20000 },
  );
}

// ---------- formatting ----------

const nowS = () => Date.now() / 1000 + S.skew;
const mins = (t) => Math.max(0, Math.round((t - nowS()) / 60));
const badgeText = (l) => RAIL[l.route] || (l.route === "SeaBus" ? "SeaBus" : l.route);
const cleanStop = (n) => n.replace(/^(North|South|East|West)bound /, "");
const near = (n) => cleanStop(n).replace(/ Station @ .*/, " Station").replace(" @ ", " & ");
const dist = (m) => m == null ? "" : m < 1000 ? `${Math.round(m / 10) * 10} m` : `${(m / 1000).toFixed(1)} km`;

const anyLive = (lines) => lines.some((l) => l.deps.some((d) => d.live));

function times(deps, more) {
  const live = deps.filter((d) => d.t - nowS() > -30);
  if (!live.length) return '<div class="times"><div class="first">–</div></div>';
  const [f, ...all] = live;
  const rest = all.slice(0, more);
  const m = mins(f.t);
  const first = m < 1 ? "Now" : `${m}<small>min</small>`;
  const others = rest.map((d) => `<span class="${d.live ? "live" : ""}">${mins(d.t)}</span>`).join(", ");
  return `<div class="times"><div class="first${f.live ? " live" : ""}">${f.live ? LIVE_SVG : ""}${first}</div>${others ? `<div class="rest">${others} min</div>` : ""}</div>`;
}

function row(l, showStop) {
  const sub = showStop && l.stop ? `${dist(l.stop.dist)} · ${esc(cleanStop(l.stop.name))}` : esc(l.long && l.kind === "bus" ? l.long : "");
  const href = showStop && l.stop ? `/s/${encodeURIComponent(l.stop.id)}` : "";
  return `<li class="row" ${href ? `data-nav="${href}"` : ""}>
    <span class="badge${l.kind !== "bus" ? " rail" : ""}${l.color === "#2B3440" ? " plain" : ""}" style="background:${esc(l.color)};color:${esc(l.text)}">${esc(badgeText(l))}</span>
    <div class="mid"><div class="head">${esc(l.headsign)}</div>${sub ? `<div class="sub">${sub}</div>` : ""}</div>
    ${times(l.deps, showStop ? 2 : 3)}</li>`;
}

function ago() {
  const s = Math.round((Date.now() - S.fetchedAt) / 1000);
  return s < 10 ? "just now" : s < 60 ? `${s} s ago` : `${Math.round(s / 60)} min ago`;
}

// ---------- views ----------

function route() {
  const p = location.pathname;
  const m = p.match(/^\/s\/([^/]+)/);
  if (m) return { view: "stop", id: decodeURIComponent(m[1]) };
  if (p === "/map") return { view: "map" };
  return { view: "nearby" };
}

function viewNearby() {
  const n = S.nearby;
  let banner = "";
  if (S.locState === "denied") banner = '<div class="banner">Location is off, so these are the stops near your last position. Turn location on for this site, or use the map.</div>';
  if (!n) {
    if (S.locState === "asking") return '<div class="status">Finding where you are…</div><ul class="rows">' + '<li class="skel"></li>'.repeat(6) + "</ul>";
    return `<div class="empty"><h2>Where are you?</h2>Allow location to see what's leaving near you, or find a stop on the map.<br><button class="btn" data-nav="/map">Open the map</button></div>`;
  }
  const first = n.lines[0]?.stop || n.stops?.[0];
  const where = first ? `Near <b>${esc(near(first.name))}</b>` : "";
  const state = !S.nearbyFresh ? "Updating…" : anyLive(n.lines) ? `Live · updated ${ago()}` : "Scheduled times";
  if (!n.lines.length) return `${banner}<div class="empty"><h2>No stops near you</h2>Nothing leaves within 1.5 km in the next 90 minutes.<br><button class="btn" data-nav="/map">Open the map</button></div>`;
  return `${banner}<div class="status ${S.nearbyFresh ? "" : "stale"}">${where}<span class="sep"></span><span>${state}</span></div>
    <ul class="rows ${S.nearbyFresh ? "" : "stale"}">${n.lines.map((l) => row(l, true)).join("")}</ul><div class="legal">${LEGAL}</div>`;
}

function viewStop(id) {
  const back = `<button class="back" data-back><svg viewBox="0 0 24 24"><path d="m15 5-7 7 7 7"/></svg>Back</button>`;
  const j = S.stop;
  if (!j || j.req !== id) return back + '<ul class="rows">' + '<li class="skel"></li>'.repeat(5) + "</ul>";
  if (j.error) return back + '<div class="empty"><h2>Stop not found</h2>It may have moved in the latest schedule.</div>';
  const s = j.stop;
  const sub = s.kind === "bus" ? `Stop ${esc(s.code)} · ${esc(s.routes.join(", "))}` : esc(s.routes.join(", "));
  return `${back}<div class="stophead"><h1>${esc(cleanStop(s.name))}</h1><p>${sub}<button class="link share" data-share>Share</button></p></div>
    <div class="status">${anyLive(j.lines) ? `Live · updated ${ago()}` : "Scheduled times"}</div>
    ${j.lines.length ? `<ul class="rows">${j.lines.map((l) => row(l, false)).join("")}</ul>` : '<div class="empty">Nothing leaves here in the next 3 hours.</div>'}
    <div class="legal">${LEGAL}</div>`;
}

function viewResults() {
  if (!S.results) return "";
  if (!S.results.length) return '<div class="empty">No stops match.</div>';
  return S.results.map((s) => `<a class="result" href="/s/${encodeURIComponent(s.id)}" data-nav="/s/${encodeURIComponent(s.id)}">
    <div class="head">${esc(cleanStop(s.name))}</div>
    <div class="sub">${s.code ? `Stop ${esc(s.code)} · ` : ""}${esc(s.routes.slice(0, 8).join(", "))}${s.dist != null ? ` · ${dist(s.dist)}` : ""}</div></a>`).join("");
}

function render() {
  const r = route();
  const searching = !$("#search").hidden;
  document.body.classList.toggle("mapview", r.view === "map" && !searching);
  const mb = $("#mapbtn");
  mb.dataset.nav = r.view === "map" ? "/" : "/map";
  mb.setAttribute("aria-label", r.view === "map" ? "List" : "Map");
  mb.innerHTML = r.view === "map"
    ? '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01"/></svg>'
    : '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M9 4 3 6v14l6-2 6 2 6-2V4l-6 2-6-2Zm0 0v14m6-12v14"/></svg>';
  let html;
  if (searching && S.query) html = viewResults();
  else if (r.view === "stop") html = viewStop(r.id);
  else html = viewNearby();
  content.innerHTML = html;
  if (r.view === "map" || innerWidth >= 840) ensureMap();
}

// ---------- navigation ----------

function go(path, replace) {
  if (path === location.pathname) return render();
  history[replace ? "replaceState" : "pushState"]({}, "", path);
  onRoute();
}

function onRoute() {
  const r = route();
  closeSearch(false);
  if (r.view === "stop") { if (S.stop?.req !== r.id) S.stop = null; render(); loadStop(r.id); }
  else { render(); content.scrollTop = 0; }
}

addEventListener("popstate", onRoute);
document.addEventListener("click", async (e) => {
  const a = e.target.closest("[data-nav],[data-back],[data-share]");
  if (!a) return;
  e.preventDefault();
  if (a.hasAttribute("data-back")) return history.length > 1 ? history.back() : go("/");
  if (a.hasAttribute("data-share")) {
    const url = location.href, title = $(".stophead h1")?.textContent || "Raincity Transit";
    try { if (navigator.share) await navigator.share({ title, url }); else { await navigator.clipboard.writeText(url); a.textContent = "Link copied"; } } catch {}
    return;
  }
  go(a.dataset.nav);
});

let debounce;
$("#searchbtn").onclick = () => { $("#search").hidden = false; $("#q").focus(); render(); };
$("#searchclose").onclick = () => closeSearch(true);
$("#search").onsubmit = (e) => { e.preventDefault(); search(S.query); };
$("#q").oninput = (e) => { S.query = e.target.value; clearTimeout(debounce); debounce = setTimeout(() => search(S.query), 150); };
function closeSearch(rerender) {
  $("#search").hidden = true; $("#q").value = ""; S.query = ""; S.results = null;
  if (rerender) render();
}

// ---------- map (loaded on first use) ----------

let map, mapReady, meMarker, maplibre;
const MAPLIBRE = "https://unpkg.com/maplibre-gl@4.7.1/dist/maplibre-gl";
const dark = matchMedia("(prefers-color-scheme: dark)");

function ensureMap() {
  if (mapReady) { map?.resize(); return mapReady; }
  mapReady = (async () => {
    const css = document.createElement("link");
    css.rel = "stylesheet"; css.href = `${MAPLIBRE}.css`;
    document.head.append(css);
    await new Promise((ok, err) => { const s = document.createElement("script"); s.src = `${MAPLIBRE}.js`; s.onload = ok; s.onerror = err; document.head.append(s); });
    maplibre = window.maplibregl;
    map = new maplibre.Map({
      container: "map",
      style: `https://tiles.openfreemap.org/styles/${dark.matches ? "dark" : "positron"}`,
      center: S.loc || DOWNTOWN, zoom: S.loc ? 15 : 13, attributionControl: { compact: true },
    });
    map.addControl(new maplibre.NavigationControl({ showCompass: false }), "bottom-right");
    await new Promise((ok) => map.on("load", ok));
    const stops = await api("/api/stops");
    const fc = { type: "FeatureCollection", features: stops.stops.map(([id, name, lat, lon, kind]) => ({ type: "Feature", properties: { id, name, kind }, geometry: { type: "Point", coordinates: [lon, lat] } })) };
    const css2 = getComputedStyle(document.documentElement);
    const ink = css2.getPropertyValue("--ink").trim(), accent = css2.getPropertyValue("--accent").trim(), surface = css2.getPropertyValue("--surface").trim();
    map.addSource("stops", { type: "geojson", data: fc });
    map.addSource("sel", { type: "geojson", data: { type: "FeatureCollection", features: [] } });
    map.addLayer({ id: "bus", type: "circle", source: "stops", minzoom: 14, filter: ["==", ["get", "kind"], "bus"],
      paint: { "circle-radius": ["interpolate", ["linear"], ["zoom"], 14, 3, 17, 6], "circle-color": ink, "circle-stroke-color": surface, "circle-stroke-width": 1.5 } });
    map.addLayer({ id: "rail", type: "circle", source: "stops", filter: ["!=", ["get", "kind"], "bus"],
      paint: { "circle-radius": ["interpolate", ["linear"], ["zoom"], 10, 4, 16, 9], "circle-color": surface, "circle-stroke-color": accent, "circle-stroke-width": 3 } });
    map.addLayer({ id: "rail-label", type: "symbol", source: "stops", minzoom: 12, filter: ["!=", ["get", "kind"], "bus"],
      layout: { "text-field": ["get", "name"], "text-size": 12, "text-offset": [0, 1.2], "text-anchor": "top", "text-font": ["Noto Sans Regular"] },
      paint: { "text-color": ink, "text-halo-color": surface, "text-halo-width": 1.5 } });
    map.addLayer({ id: "sel", type: "circle", source: "sel", paint: { "circle-radius": 10, "circle-color": accent, "circle-stroke-color": surface, "circle-stroke-width": 3 } });
    for (const id of ["bus", "rail"]) {
      map.on("click", id, (e) => go(`/s/${encodeURIComponent(e.features[0].properties.id)}`));
      map.on("mouseenter", id, () => (map.getCanvas().style.cursor = "pointer"));
      map.on("mouseleave", id, () => (map.getCanvas().style.cursor = ""));
    }
    mapMe(); mapNearby();
    if (S.stop?.stop) mapFocus(S.stop.stop);
  })().catch(() => { mapReady = null; });
  return mapReady;
}

function mapMe() {
  if (!map || !S.loc) return;
  if (!meMarker) { const el = document.createElement("div"); el.className = "me"; meMarker = new maplibre.Marker({ element: el }).setLngLat(S.loc).addTo(map); }
  else meMarker.setLngLat(S.loc);
}

let centred = false;
function mapNearby() {
  if (!map || !S.loc || centred || route().view === "stop") return;
  centred = true;
  map.jumpTo({ center: S.loc, zoom: 15.5 });
}

function mapFocus(stop) {
  if (!map?.getSource("sel")) return;
  map.getSource("sel").setData({ type: "Feature", geometry: { type: "Point", coordinates: [stop.lon, stop.lat] } });
  map.easeTo({ center: [stop.lon, stop.lat], zoom: Math.max(map.getZoom(), 15.5), duration: 300 });
}

// ---------- refresh ----------

setInterval(() => { if (!document.hidden && $("#search").hidden) render(); }, 10000);
setInterval(() => {
  if (document.hidden) return;
  const r = route();
  if (r.view === "stop") loadStop(r.id); else loadNearby();
}, 20000);
document.addEventListener("visibilitychange", () => { if (!document.hidden) { const r = route(); r.view === "stop" ? loadStop(r.id) : loadNearby(); } });

onRoute();
startLocation();
if ("serviceWorker" in navigator) navigator.serviceWorker.register("/sw.js").catch(() => {});
