mod gtfs;
mod seo;

use axum::{
    Json, Router,
    extract::{Path, Query, State},
    http::{HeaderMap, HeaderValue, StatusCode, header},
    response::{IntoResponse, Response},
    routing::get,
};
use chrono::Utc;
use gtfs::{Feed, Realtime};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    sync::{Arc, RwLock, atomic::{AtomicI64, Ordering}},
    time::{Duration, Instant},
};
use tower_http::{compression::CompressionLayer, services::{ServeDir, ServeFile}, set_header::SetResponseHeaderLayer};

const STATIC_URL: &str = "https://gtfs-static.translink.ca/gtfs/google_transit.zip";
const RT_URL: &str = "https://gtfsapi.translink.ca/v3/gtfsrealtime";
/// TransLink's key allows 1,000 requests a day; keep a margin for restarts.
const RT_DAILY_BUDGET: i64 = 900;
const RT_MIN_INTERVAL: i64 = 30;
/// Stop polling when nobody has asked for departures for this long.
const RT_IDLE: i64 = 15 * 60;

struct App {
    /// web/index.html, with `<!--seo-->` and `<!--view-->` blocks that stop pages fill in.
    index: String,
    feed: RwLock<Arc<Feed>>,
    rt: RwLock<Arc<Realtime>>,
    rt_fetched: AtomicI64,
    last_demand: AtomicI64,
    stops_json: RwLock<Arc<(String, Vec<u8>)>>,
}

type S = State<Arc<App>>;

fn now() -> i64 {
    Utc::now().timestamp()
}

#[tokio::main]
async fn main() {
    let http = reqwest::Client::builder().timeout(Duration::from_secs(60)).build().unwrap();
    let (feed, modified) = loop {
        match fetch_static(&http).await {
            Ok(v) => break v,
            Err(e) => {
                eprintln!("static GTFS: {e}; retrying in 30 s");
                tokio::time::sleep(Duration::from_secs(30)).await;
            }
        }
    };
    let web = std::env::var("WEB_DIR").unwrap_or_else(|_| "../web".into());
    let app = Arc::new(App {
        index: std::fs::read_to_string(format!("{web}/index.html")).unwrap_or_default(),
        stops_json: RwLock::new(Arc::new(stops_json(&feed))),
        feed: RwLock::new(Arc::new(feed)),
        rt: RwLock::new(Arc::new(Realtime::default())),
        rt_fetched: AtomicI64::new(0),
        last_demand: AtomicI64::new(now()),
    });
    tokio::spawn(static_loop(app.clone(), http.clone(), modified));
    match std::env::var("TRANSLINK_API_KEY") {
        Ok(key) if !key.is_empty() => {
            tokio::spawn(rt_loop(app.clone(), http, key));
        }
        _ => eprintln!("TRANSLINK_API_KEY not set: schedule only"),
    }

    let router = Router::new()
        .route("/s/{id}", get(seo::stop_page))
        .route("/sitemap.xml", get(seo::sitemap))
        .route("/api/nearby", get(nearby))
        .route("/api/stops", get(all_stops))
        .route("/api/stops/{id}", get(stop))
        .route("/api/search", get(search))
        .route("/api/health", get(health))
        .with_state(app)
        .route_service("/privacy", ServeFile::new(format!("{web}/privacy.html")))
        .fallback_service(ServeDir::new(&web).fallback(ServeFile::new(format!("{web}/index.html"))))
        // Static files revalidate (cheap 304s) so Cloudflare and browsers never keep an old app.js;
        // the service worker is what makes repeat loads instant.
        .layer(SetResponseHeaderLayer::if_not_present(header::CACHE_CONTROL, HeaderValue::from_static("no-cache")))
        .layer(CompressionLayer::new());
    let addr = std::env::var("LISTEN").unwrap_or_else(|_| "0.0.0.0:8080".into());
    let listener = tokio::net::TcpListener::bind(&addr).await.unwrap();
    eprintln!("listening on {addr}");
    axum::serve(listener, router)
        .with_graceful_shutdown(async {
            let _ = tokio::signal::ctrl_c().await;
        })
        .await
        .unwrap();
}

// ---------- data refresh ----------

async fn fetch_static(http: &reqwest::Client) -> Result<(Feed, String), String> {
    let t = Instant::now();
    let res = http.get(STATIC_URL).send().await.map_err(|e| e.to_string())?.error_for_status().map_err(|e| e.to_string())?;
    let modified = header_str(res.headers(), header::LAST_MODIFIED);
    let bytes = res.bytes().await.map_err(|e| e.to_string())?;
    let feed = tokio::task::spawn_blocking(move || Feed::load_zip(&bytes)).await.map_err(|e| e.to_string())??;
    eprintln!(
        "static GTFS {} loaded in {:?}: {} stops, {} trips",
        feed.version,
        t.elapsed(),
        feed.stops.len(),
        feed.trips.len()
    );
    Ok((feed, modified))
}

fn header_str(h: &HeaderMap, name: header::HeaderName) -> String {
    h.get(name).and_then(|v| v.to_str().ok()).unwrap_or("").to_string()
}

/// TransLink posts a new static feed about weekly; check every 3 hours.
async fn static_loop(app: Arc<App>, http: reqwest::Client, mut modified: String) {
    loop {
        tokio::time::sleep(Duration::from_secs(3 * 3600)).await;
        let head = match http.head(STATIC_URL).send().await {
            Ok(r) => header_str(r.headers(), header::LAST_MODIFIED),
            Err(e) => {
                eprintln!("static HEAD: {e}");
                continue;
            }
        };
        if head.is_empty() || head == modified {
            continue;
        }
        match fetch_static(&http).await {
            Ok((feed, m)) => {
                modified = m;
                *app.stops_json.write().unwrap() = Arc::new(stops_json(&feed));
                *app.feed.write().unwrap() = Arc::new(feed);
                // Realtime maps trips by index into the old feed.
                *app.rt.write().unwrap() = Arc::new(Realtime::default());
                app.rt_fetched.store(0, Ordering::Relaxed);
            }
            Err(e) => eprintln!("static refresh: {e}"),
        }
    }
}

/// Poll trip updates only while people use the app, spreading the daily quota.
async fn rt_loop(app: Arc<App>, http: reqwest::Client, key: String) {
    let mut day = String::new();
    let mut used = 0i64;
    loop {
        tokio::time::sleep(Duration::from_secs(1)).await;
        let n = now();
        let local = gtfs::local_now();
        let today = local.format("%Y%m%d").to_string();
        if today != day {
            day = today;
            used = 0;
        }
        if n - app.last_demand.load(Ordering::Relaxed) > RT_IDLE {
            continue;
        }
        let secs_left = 86400 - local.time().num_seconds_from_midnight_i64();
        let interval = RT_MIN_INTERVAL.max(secs_left / (RT_DAILY_BUDGET - used).max(1));
        if n - app.rt_fetched.load(Ordering::Relaxed) < interval {
            continue;
        }
        used += 1;
        app.rt_fetched.store(n, Ordering::Relaxed);
        let res = async {
            let b = http.get(RT_URL).query(&[("apikey", &key)]).send().await?.error_for_status()?.bytes().await?;
            Ok::<_, reqwest::Error>(b)
        }
        .await;
        match res {
            Ok(bytes) => {
                let feed = app.feed.read().unwrap().clone();
                match Realtime::parse(&bytes, &feed) {
                    Ok(rt) => *app.rt.write().unwrap() = Arc::new(rt),
                    Err(e) => eprintln!("realtime decode: {e}"),
                }
            }
            Err(e) => eprintln!("realtime fetch: {}", e.without_url()),
        }
    }
}

trait SecsFromMidnight {
    fn num_seconds_from_midnight_i64(&self) -> i64;
}
impl SecsFromMidnight for chrono::NaiveTime {
    fn num_seconds_from_midnight_i64(&self) -> i64 {
        chrono::Timelike::num_seconds_from_midnight(self) as i64
    }
}

// ---------- responses ----------

fn snapshot(app: &App) -> (Arc<Feed>, Arc<Realtime>) {
    app.last_demand.store(now(), Ordering::Relaxed);
    (app.feed.read().unwrap().clone(), app.rt.read().unwrap().clone())
}

fn json_resp(v: Value, started: Instant, cache: &str) -> Response {
    let mut r = Json(v).into_response();
    let h = r.headers_mut();
    h.insert(header::CACHE_CONTROL, HeaderValue::from_str(cache).unwrap());
    h.insert(
        "server-timing",
        HeaderValue::from_str(&format!("app;dur={:.2}", started.elapsed().as_secs_f64() * 1000.0)).unwrap(),
    );
    r
}

fn place_json(f: &Feed, p: u32, dist: Option<f64>) -> Value {
    let s = &f.stops[p as usize];
    let mut v = json!({
        "id": s.id, "code": s.code, "name": s.name, "lat": s.lat, "lon": s.lon,
        "kind": f.kind(p).as_str(),
        "routes": s.routes.iter().map(|&r| route_label(f, r)).collect::<Vec<_>>(),
    });
    if let Some(d) = dist {
        v["dist"] = json!(d.round() as i64);
    }
    v
}

fn route_label(f: &Feed, r: u16) -> String {
    let r = &f.routes[r as usize];
    if r.short.is_empty() { r.long.clone() } else { r.short.clone() }
}

/// Departures at a place grouped into lines (route + headsign), soonest first.
fn lines_at(f: &Feed, rt: &Realtime, place: u32, window: i64, per_line: usize) -> Vec<(u16, String, Vec<gtfs::Departure>)> {
    let now = gtfs::local_now();
    let mut groups: Vec<(u16, String, Vec<gtfs::Departure>)> = Vec::new();
    let mut ix: HashMap<(u16, String), usize> = HashMap::new();
    let mut all: Vec<gtfs::Departure> = f.stops[place as usize]
        .members
        .iter()
        .flat_map(|&m| f.departures(m, now, window, rt))
        .collect();
    all.sort_by_key(|d| d.t);
    for d in all {
        let trip = &f.trips[d.trip as usize];
        let key = (trip.route, trip.headsign.clone());
        let i = *ix.entry(key).or_insert_with(|| {
            groups.push((trip.route, trip.headsign.clone(), vec![]));
            groups.len() - 1
        });
        if groups[i].2.len() < per_line {
            groups[i].2.push(d);
        }
    }
    groups
}

fn line_json(f: &Feed, route: u16, headsign: &str, deps: &[gtfs::Departure]) -> Value {
    let r = &f.routes[route as usize];
    json!({
        "route": route_label(f, route),
        "long": r.long,
        "kind": r.kind.as_str(),
        "color": r.color,
        "text": r.text,
        "headsign": headsign,
        "deps": deps.iter().map(|d| json!({"t": d.t, "live": d.live, "delay": d.t - d.sched})).collect::<Vec<_>>(),
    })
}

#[derive(Deserialize)]
struct NearQ {
    lat: f64,
    lon: f64,
}

/// Every line near the rider, taken from the nearest stop that serves it.
async fn nearby(State(app): S, Query(q): Query<NearQ>) -> Response {
    let t = Instant::now();
    let (f, rt) = snapshot(&app);
    let mut places = f.near(q.lat, q.lon, 500.0);
    if places.len() < 4 {
        places = f.near(q.lat, q.lon, 1500.0);
    }
    places.truncate(15);
    let mut seen: HashMap<(u16, String), ()> = HashMap::new();
    let mut lines = Vec::new();
    let mut used = vec![false; places.len()];
    for (i, &(p, dist)) in places.iter().enumerate() {
        for (route, headsign, deps) in lines_at(&f, &rt, p, 90 * 60, 3) {
            if deps.is_empty() || seen.insert((route, headsign.clone()), ()).is_some() {
                continue;
            }
            used[i] = true;
            let mut l = line_json(&f, route, &headsign, &deps);
            l["stop"] = place_json(&f, p, Some(dist));
            l["stop"].as_object_mut().unwrap().remove("routes");
            lines.push(l);
        }
    }
    // Clients title the screen "Near <first stop>", so list only stops that something leaves from (all of them if none do).
    let any = used.contains(&true);
    let stops: Vec<Value> = places.iter().zip(&used).filter(|(_, u)| **u || !any).map(|(&(p, d), _)| place_json(&f, p, Some(d))).collect();
    json_resp(json!({"now": now(), "live": rt.feed_ts, "lines": lines, "stops": stops}), t, "no-store")
}

async fn stop(State(app): S, Path(id): Path<String>) -> Response {
    let t = Instant::now();
    let (f, rt) = snapshot(&app);
    let Some(&p) = f.stop_ix.get(&id) else {
        return (StatusCode::NOT_FOUND, Json(json!({"error": "unknown stop"}))).into_response();
    };
    // A platform id resolves to its station.
    let p = f.stops[p as usize].parent.unwrap_or(p);
    let lines: Vec<Value> = lines_at(&f, &rt, p, 3 * 3600, 5)
        .iter()
        .map(|(r, h, d)| line_json(&f, *r, h, d))
        .collect();
    json_resp(json!({"now": now(), "live": rt.feed_ts, "stop": place_json(&f, p, None), "lines": lines}), t, "no-store")
}

#[derive(Deserialize)]
struct SearchQ {
    q: String,
    lat: Option<f64>,
    lon: Option<f64>,
}

/// Stops by number, name, or a route they serve.
async fn search(State(app): S, Query(q): Query<SearchQ>) -> Response {
    let t = Instant::now();
    let f = app.feed.read().unwrap().clone();
    let query = q.q.trim().to_lowercase();
    if query.is_empty() {
        return json_resp(json!({"stops": []}), t, "public, max-age=3600");
    }
    let words: Vec<&str> = query.split_whitespace().collect();
    let mut hits: Vec<(u8, f64, u32)> = Vec::new();
    for (i, s) in f.stops.iter().enumerate() {
        if !s.place {
            continue;
        }
        let codes = || s.members.iter().map(|&m| f.stops[m as usize].code.as_str());
        let rank = if codes().any(|c| c == query) {
            0
        } else if s.search.starts_with(&query) {
            1
        } else if words.iter().all(|w| s.search.contains(w)) {
            2
        } else if query.len() >= 3 && codes().any(|c| c.starts_with(&query)) {
            3
        } else if s.routes.iter().any(|&r| route_label(&f, r).to_lowercase() == query) {
            4
        } else {
            continue;
        };
        let d = match (q.lat, q.lon) {
            (Some(la), Some(lo)) => gtfs::dist_m(la, lo, s.lat, s.lon),
            _ => 0.0,
        };
        hits.push((rank, d, i as u32));
    }
    hits.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.total_cmp(&b.1)));
    hits.truncate(25);
    let has_loc = q.lat.is_some() && q.lon.is_some();
    let stops: Vec<Value> = hits.iter().map(|&(_, d, p)| place_json(&f, p, has_loc.then_some(d))).collect();
    json_resp(json!({"stops": stops}), t, "public, max-age=300")
}

/// Every place as compact rows for the map: [id, name, lat, lon, kind].
fn stops_json(f: &Feed) -> (String, Vec<u8>) {
    let rows: Vec<Value> = f
        .stops
        .iter()
        .enumerate()
        .filter(|(_, s)| s.place)
        .map(|(i, s)| json!([s.id, s.name, (s.lat * 1e5).round() / 1e5, (s.lon * 1e5).round() / 1e5, f.kind(i as u32).as_str()]))
        .collect();
    let body = serde_json::to_vec(&json!({"version": f.version, "stops": rows})).unwrap();
    (format!("\"{}-{}\"", f.version, body.len()), body)
}

async fn all_stops(State(app): S, headers: HeaderMap) -> Response {
    let s = app.stops_json.read().unwrap().clone();
    if header_str(&headers, header::IF_NONE_MATCH) == s.0 {
        return StatusCode::NOT_MODIFIED.into_response();
    }
    (
        [
            (header::CONTENT_TYPE, "application/json".to_string()),
            (header::ETAG, s.0.clone()),
            (header::CACHE_CONTROL, "public, max-age=3600".to_string()),
        ],
        s.1.clone(),
    )
        .into_response()
}

async fn health(State(app): S) -> Json<Value> {
    let f = app.feed.read().unwrap().clone();
    let rt = app.rt.read().unwrap().clone();
    Json(json!({
        "version": f.version,
        "stops": f.stops.len(),
        "trips": f.trips.len(),
        "realtime_age": if rt.feed_ts > 0 { Some(now() - rt.feed_ts) } else { None },
        "realtime_trips": rt.trips.len(),
    }))
}
