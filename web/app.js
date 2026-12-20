// Raincity Transit web app. No framework: state → HTML strings.
const $ = (s) => document.querySelector(s);
const content = $("#content"), view = $("#view");
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const store = {
  get(k) { try { return JSON.parse(localStorage.getItem(k)); } catch { return null; } },
  set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch {} },
};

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
      const first = S.locState === "asking";
      S.locState = e.code === 1 ? "denied" : "unavailable";
      // Only the first failure jumps to the map; later timeouts mustn't yank someone off the list.
      if (first && route().view === "nearby" && !S.nearby) go("/map", true); else render();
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
  // An hour or more away reads better as a clock time ("4:35") than as "135 min".
  const first = m < 1 ? "Now" : m < 60 ? `${m}<small>min</small>` : clock(f.t);
  const others = rest.map((d) => `<span class="${d.live ? "live" : ""}">${mins(d.t) < 60 ? mins(d.t) : clock(d.t)}</span>`).join(", ");
  const unit = rest.length && mins(rest[rest.length - 1].t) < 60 ? " min" : "";
  return `<div class="times"><div class="first${f.live ? " live" : ""}">${f.live ? LIVE_SVG : ""}${first}</div>${others ? `<div class="rest">${others}${unit}</div>` : ""}</div>`;
}

// BC is on UTC−7 all year since Nov 2026; browsers' tz data may not know that yet.
const clock = (t) => { const d = new Date((t - 7 * 3600) * 1000); return `${d.getUTCHours() % 12 || 12}:${String(d.getUTCMinutes()).padStart(2, "0")}`; };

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
    return `<div class="empty"><h2>Where are you?</h2>Allow location to see what's leaving near you, or search for a stop above.<br><button class="btn" data-nav="/map">Open the map</button></div>`;
  }
  const first = n.lines[0]?.stop || n.stops?.[0];
  const where = first ? `Near <b>${esc(near(first.name))}</b>` : "";
  const state = !S.nearbyFresh ? "Updating…" : anyLive(n.lines) ? `Live · updated ${ago()}` : "Scheduled times";
  if (!n.lines.length) return `${banner}<div class="empty"><h2>No stops near you</h2>Nothing leaves within 1.5 km in the next 90 minutes.<br><button class="btn" data-nav="/map">Open the map</button></div>`;
  return `${banner}<div class="status ${S.nearbyFresh ? "" : "stale"}">${where}<span class="sep"></span><span>${state}</span></div>
    <ul class="rows ${S.nearbyFresh ? "" : "stale"}">${n.lines.map((l) => row(l, true)).join("")}</ul>`;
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
    `;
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
  const searching = !!S.query;
  $("#searchclose").hidden = !searching && document.activeElement !== $("#q");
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
  view.innerHTML = html;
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
  const a = e.target.closest("[data-nav],[data-back],[data-share],[data-feedback]");
  if (!a) return;
  e.preventDefault();
  if (a.hasAttribute("data-feedback")) return sendFeedback(e.detail === 0, a); // 0: Enter/Space, not a pointer
  if (a.hasAttribute("data-back")) return history.length > 1 ? history.back() : go("/");
  if (a.hasAttribute("data-share")) {
    const url = location.href, title = $(".stophead h1")?.textContent || "Raincity Transit";
    try { if (navigator.share) await navigator.share({ title, url }); else { await navigator.clipboard.writeText(url); a.textContent = "Link copied"; } } catch {}
    return;
  }
  go(a.dataset.nav);
});

let debounce;
$("#q").onfocus = () => { $("#searchclose").hidden = false; };
$("#q").onblur = () => { if (!S.query) $("#searchclose").hidden = true; };
$("#searchclose").onclick = () => closeSearch(true);
$("#search").onsubmit = (e) => { e.preventDefault(); search(S.query); };
$("#q").oninput = (e) => { S.query = e.target.value; clearTimeout(debounce); debounce = setTimeout(() => search(S.query), 150); };
function closeSearch(rerender) {
  $("#q").value = ""; $("#q").blur(); S.query = ""; S.results = null;
  if (rerender) render();
}

// ---------- feedback (SPEC "Feedback") ----------

const SUPPORT = "support@borodutch.com";

/** The feedback email: room to write, then what we'd ask anyway. Never the URL (it can carry ?at= and stops). */
function feedbackMail(ua = navigator.userAgent, language = navigator.language, touch = navigator.maxTouchPoints) {
  const b = [["Edge", /Edg(?:iOS|A)?\/(\d+)/], ["Opera", /OPR\/(\d+)/], ["Samsung Internet", /SamsungBrowser\/(\d+)/], ["Firefox", /(?:Firefox|FxiOS)\/(\d+)/], ["Chrome", /(?:Chrome|CriOS)\/(\d+)/], ["Safari", /Version\/(\d+)[.\d]* .*Safari/]]
    .map(([n, r]) => [n, ua.match(r)]).find(([, m]) => m);
  // iPadOS Safari says it's a Mac; only the touch screen gives it away.
  const ipad = /iPad/.test(ua) || (/Macintosh/.test(ua) && touch > 1);
  const os = ipad ? "iPadOS" : [["Android", /Android/], ["iOS", /iPhone|iPad/], ["ChromeOS", /CrOS/], ["macOS", /Mac OS X/], ["Windows", /Windows/], ["Linux", /Linux/]].find(([, r]) => r.test(ua))?.[0];
  const system = [b && `${b[0]} ${b[1][1]}`, os].filter(Boolean).join(" on ");
  const subject = "Raincity Transit feedback (Web)";
  const details = [["App", "Raincity Transit Web"], ["System", system], ["Language", language]].filter(([, x]) => x).map(([k, x]) => `${k}: ${x}\n`).join("");
  const url = `mailto:${SUPPORT}?subject=${encodeURIComponent(subject)}&body=${encodeURIComponent(`\n\n--\n${details}`.replace(/\n/g, "\r\n"))}`;
  return { url, text: `To: ${SUPPORT}\nSubject: ${subject}\n\n${details}` };
}

// A page can't tell whether a mail app took the link, so the toast always offers the address and details to copy.
// Followed in place (no new tab, which mail apps leave behind empty): a native mail app taking it doesn't unload the page.
// From the keyboard, focus goes to Copy, which the toast's place at the end of the page would otherwise put out of reach,
// and comes back to the button or link it started from.
function sendFeedback(keyboard, from) {
  const f = feedbackMail();
  location.href = f.url;
  toast("No email app opened? Copy the address and details, then paste them into an email.", () => {
    // Copy disappears with the next message. The opener may be hidden by now (the footer on the map view): then the header.
    if (document.activeElement === $("#toastcopy")) from.focus({ preventScroll: !keyboard });
    if (document.activeElement === $("#toastcopy")) $(".top [data-feedback]").focus();
    new Promise((ok) => ok(navigator.clipboard.writeText(f.text))) // inside the click; a missing API rejects
      .then(() => toast(`Copied. Send them to ${SUPPORT}.`), () => toast(`Write to ${SUPPORT}.`));
  });
  if (keyboard) $("#toastcopy").focus();
}

// Stays while a mouse points at it or Copy has the focus (activeElement, which also holds while a mail app has the window).
let toastTimer, toastMs, hovered = false;
const pinned = () => hovered || $("#toast").contains(document.activeElement);
const hideLater = () => {
  clearTimeout(toastTimer);
  if (pinned()) return;
  toastTimer = setTimeout(() => { if (!pinned()) { $("#toast").hidden = true; $("#announce").textContent = ""; } }, toastMs);
};
function toast(text, copy) {
  $("#toasttext").textContent = text;
  $("#toastcopy").hidden = !copy;
  $("#toastcopy").onclick = copy;
  $("#toast").hidden = false;
  // The always-present live region announces it (one that appears with its text already in is often skipped).
  $("#announce").textContent = "";
  setTimeout(() => { $("#announce").textContent = text; }, 50);
  toastMs = copy ? 8000 : 4000;
  hideLater();
}
// ?.: an older cached page has no toast. Only a mouse hovers: a finger's tap mustn't pin it.
$("#toast")?.addEventListener("pointerenter", (e) => { if (e.pointerType === "mouse") { hovered = true; clearTimeout(toastTimer); } });
$("#toast")?.addEventListener("pointerleave", () => { hovered = false; hideLater(); });
$("#toast")?.addEventListener("focusin", () => clearTimeout(toastTimer));
$("#toast")?.addEventListener("focusout", () => setTimeout(hideLater)); // after focus has moved

// ---------- map (loaded on first use) ----------

// M is the map adapter: {me(lngLat), jump(lngLat, zoom), focus(lngLat), resize()}.
// MapLibre (vector, WebGL) when the browser has WebGL; Leaflet + raster tiles otherwise
// (LibreWolf and other hardened browsers turn WebGL off).
let M, mapReady;
const MAPLIBRE = "https://unpkg.com/maplibre-gl@4.7.1/dist/maplibre-gl";
const LEAFLET = "https://unpkg.com/leaflet@1.9.4/dist/leaflet";
const dark = matchMedia("(prefers-color-scheme: dark)");
const HIT = matchMedia("(pointer: coarse)").matches ? 22 : 14; // px around a stop dot that still selects it

const loadCss = (href) => { const l = document.createElement("link"); l.rel = "stylesheet"; l.href = href; document.head.append(l); };
const loadJs = (src) => new Promise((ok, err) => { const s = document.createElement("script"); s.src = src; s.onload = ok; s.onerror = err; document.head.append(s); });
const hasWebGL = () => { try { const c = document.createElement("canvas"); return !!(c.getContext("webgl2") || c.getContext("webgl")); } catch { return false; } };
const colors = () => { const c = getComputedStyle(document.documentElement); return Object.fromEntries(["ink", "accent", "surface"].map((k) => [k, c.getPropertyValue(`--${k}`).trim()])); };
const openStop = (id) => go(`/s/${encodeURIComponent(id)}`);

function ensureMap() {
  if (mapReady) { M?.resize(); return mapReady; }
  mapReady = (async () => {
    const stops = api("/api/stops");
    M = hasWebGL() ? await vectorMap(stops) : await rasterMap(stops);
    mapMe(); mapNearby();
    if (S.stop?.stop) mapFocus(S.stop.stop);
  })().catch(() => { $("#map").innerHTML = '<div class="empty">The map couldn’t load. Search still works.</div>'; });
  return mapReady;
}

async function rasterMap(stopsP) {
  loadCss(`${LEAFLET}.css`);
  await loadJs(`${LEAFLET}.js`);
  const L = window.L, { accent, surface } = colors();
  const ll = ([lon, lat]) => [lat, lon];
  const m = L.map("map", { zoomControl: false, preferCanvas: true }).setView(ll(S.loc || DOWNTOWN), S.loc ? 15 : 13);
  L.control.zoom({ position: "bottomright" }).addTo(m);
  // ponytail: OSM's own tiles, fine for this low-volume fallback; move to a hosted raster source if it gets traffic.
  L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", { maxZoom: 19, attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>' }).addTo(m);
  const r = L.canvas({ padding: 0.3, tolerance: HIT }), bus = L.layerGroup().addTo(m), rail = L.layerGroup().addTo(m);
  // Every stop is a ring in the accent colour on a surface fill; stations are bigger and bolder.
  const busR = () => Math.min(6, Math.max(2, m.getZoom() - 11));
  for (const [id, name, lat, lon, kind] of (await stopsP).stops) {
    const b = kind === "bus";
    const mk = L.circleMarker([lat, lon], { renderer: r, radius: b ? busR() : 7, weight: b ? 1.5 : 3, color: accent, fillColor: surface, fillOpacity: 1 });
    mk.on("click", () => openStop(id));
    if (!b) mk.bindTooltip(name, { direction: "bottom", offset: [0, 8] });
    (b ? bus : rail).addLayer(mk);
  }
  rail.eachLayer((l) => l.bringToFront());
  m.on("zoomend", () => bus.eachLayer((l) => l.setRadius(busR())));
  let me, sel;
  return {
    me(p) { me ? me.setLatLng(ll(p)) : (me = L.marker(ll(p), { icon: L.divIcon({ className: "me", iconSize: [16, 16] }), interactive: false }).addTo(m)); },
    jump(p, z) { m.setView(ll(p), z); },
    focus(p) {
      sel ? sel.setLatLng(ll(p)) : (sel = L.circleMarker(ll(p), { renderer: r, radius: 10, weight: 3, color: surface, fillColor: accent, fillOpacity: 1, interactive: false }).addTo(m));
      m.setView(ll(p), Math.max(m.getZoom(), 16));
    },
    resize() { m.invalidateSize(); },
  };
}

async function vectorMap(stopsP) {
  loadCss(`${MAPLIBRE}.css`);
  await loadJs(`${MAPLIBRE}.js`);
  const maplibre = window.maplibregl;
  {
    const map = new maplibre.Map({
      container: "map",
      style: `https://tiles.openfreemap.org/styles/${dark.matches ? "dark" : "positron"}`,
      center: S.loc || DOWNTOWN, zoom: S.loc ? 15 : 13, attributionControl: { compact: true },
    });
    map.addControl(new maplibre.NavigationControl({ showCompass: false }), "bottom-right");
    await new Promise((ok) => map.on("load", ok));
    const stops = await stopsP;
    const fc = { type: "FeatureCollection", features: stops.stops.map(([id, name, lat, lon, kind]) => ({ type: "Feature", properties: { id, name, kind }, geometry: { type: "Point", coordinates: [lon, lat] } })) };
    const { ink, accent, surface } = colors();
    map.addSource("stops", { type: "geojson", data: fc });
    map.addSource("sel", { type: "geojson", data: { type: "FeatureCollection", features: [] } });
    // Every stop is a ring in the accent colour on a surface fill; stations are bigger and bolder.
    map.addLayer({ id: "bus", type: "circle", source: "stops", filter: ["==", ["get", "kind"], "bus"],
      paint: { "circle-radius": ["interpolate", ["linear"], ["zoom"], 10, 1.5, 13, 2.5, 17, 6], "circle-color": surface, "circle-stroke-color": accent,
        "circle-stroke-width": ["interpolate", ["linear"], ["zoom"], 10, 1, 14, 2] } });
    map.addLayer({ id: "rail", type: "circle", source: "stops", filter: ["!=", ["get", "kind"], "bus"],
      paint: { "circle-radius": ["interpolate", ["linear"], ["zoom"], 10, 4, 16, 9], "circle-color": surface, "circle-stroke-color": accent, "circle-stroke-width": 3 } });
    map.addLayer({ id: "rail-label", type: "symbol", source: "stops", minzoom: 12, filter: ["!=", ["get", "kind"], "bus"],
      layout: { "text-field": ["get", "name"], "text-size": 12, "text-offset": [0, 1.2], "text-anchor": "top", "text-font": ["Noto Sans Regular"] },
      paint: { "text-color": ink, "text-halo-color": surface, "text-halo-width": 1.5 } });
    map.addLayer({ id: "sel", type: "circle", source: "sel", paint: { "circle-radius": 10, "circle-color": accent, "circle-stroke-color": surface, "circle-stroke-width": 3 } });
    // Generous hit area: the nearest stop within HIT px of the tap/click, not just the dot itself.
    const nearestStop = (pt) => {
      const fs = map.queryRenderedFeatures([[pt.x - HIT, pt.y - HIT], [pt.x + HIT, pt.y + HIT]], { layers: ["bus", "rail"] });
      let best, bd = Infinity;
      for (const f of fs) { const p = map.project(f.geometry.coordinates); const d = Math.hypot(p.x - pt.x, p.y - pt.y); if (d < bd) { bd = d; best = f; } }
      return best;
    };
    map.on("click", (e) => { const f = nearestStop(e.point); if (f) openStop(f.properties.id); });
    map.on("mousemove", (e) => { map.getCanvas().style.cursor = nearestStop(e.point) ? "pointer" : ""; });
    let me;
    return {
      me(p) { if (me) return me.setLngLat(p); const el = document.createElement("div"); el.className = "me"; me = new maplibre.Marker({ element: el }).setLngLat(p).addTo(map); },
      jump(p, z) { map.jumpTo({ center: p, zoom: z }); },
      focus(p) {
        map.getSource("sel").setData({ type: "Feature", geometry: { type: "Point", coordinates: p } });
        map.easeTo({ center: p, zoom: Math.max(map.getZoom(), 15.5), duration: 300 });
      },
      resize() { map.resize(); },
    };
  }
}

function mapMe() { if (M && S.loc) M.me(S.loc); }

let centred = false;
function mapNearby() {
  if (!M || !S.loc || centred || route().view === "stop") return;
  centred = true;
  M.jump(S.loc, 15.5);
}

function mapFocus(stop) { M?.focus([stop.lon, stop.lat]); }

// ---------- refresh ----------

setInterval(() => { if (!document.hidden && !S.query) render(); }, 10000);
setInterval(() => {
  if (document.hidden) return;
  const r = route();
  if (r.view === "stop") loadStop(r.id); else loadNearby();
}, 20000);
document.addEventListener("visibilitychange", () => { if (!document.hidden) { const r = route(); r.view === "stop" ? loadStop(r.id) : loadNearby(); } });

onRoute();
startLocation();
if ("serviceWorker" in navigator) navigator.serviceWorker.register("/sw.js").catch(() => {});
