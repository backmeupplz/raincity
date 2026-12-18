//! Static GTFS index plus the realtime overlay. Everything lives in memory;
//! a query is a few binary searches over per-stop departure lists.

use chrono::{DateTime, Datelike, Duration, FixedOffset, NaiveDate};

use std::collections::HashMap;

pub type Files<'a> = &'a dyn Fn(&str) -> Option<&'a [u8]>;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Bus,
    Rail,
    Ferry,
    Commuter,
}

impl Kind {
    pub fn as_str(self) -> &'static str {
        match self {
            Kind::Bus => "bus",
            Kind::Rail => "rail",
            Kind::Ferry => "ferry",
            Kind::Commuter => "commuter",
        }
    }
}

pub struct Stop {
    pub id: String,
    pub code: String,
    pub name: String,
    pub lat: f64,
    pub lon: f64,
    pub parent: Option<u32>,
    /// Platforms that belong to this place: itself, or a station's children.
    pub members: Vec<u32>,
    /// Routes that stop here (filled for places only).
    pub routes: Vec<u16>,
    pub place: bool,
    pub search: String,
}

pub struct Route {
    pub short: String,
    pub long: String,
    pub kind: Kind,
    pub color: &'static str,
    pub text: &'static str,
}

pub struct Trip {
    pub route: u16,
    pub service: u16,
    pub headsign: String,
}

#[derive(Clone, Copy)]
pub struct Dep {
    /// Seconds after the service day's midnight; may exceed 24 h.
    pub t: u32,
    pub trip: u32,
    pub seq: u16,
}

struct Service {
    days: u8, // bit 0 = Monday
    start: u32,
    end: u32,
    add: Vec<u32>,
    remove: Vec<u32>,
}

pub struct Feed {
    pub version: String,
    pub stops: Vec<Stop>,
    pub stop_ix: HashMap<String, u32>,
    pub routes: Vec<Route>,
    pub trips: Vec<Trip>,
    pub trip_ix: HashMap<String, u32>,
    services: Vec<Service>,
    /// Departures per platform, sorted by `t`.
    pub deps: Vec<Vec<Dep>>,
    grid: HashMap<(i32, i32), Vec<u32>>,
}

// ---------- realtime ----------

#[derive(Default)]
pub struct Realtime {
    pub feed_ts: i64,
    pub trips: HashMap<u32, RtTrip>,
}

pub struct RtTrip {
    pub start_date: u32,
    pub canceled: bool,
    /// (stop_sequence, estimated unix time or None for NO_DATA, delay seconds)
    pub stus: Vec<(u16, Option<i64>, i32)>,
}

pub mod pb {
    //! The slice of gtfs-realtime.proto we read. Unknown fields are skipped.
    #[derive(Clone, PartialEq, prost::Message)]
    pub struct FeedMessage {
        #[prost(message, optional, tag = "1")]
        pub header: Option<FeedHeader>,
        #[prost(message, repeated, tag = "2")]
        pub entity: Vec<FeedEntity>,
    }
    #[derive(Clone, PartialEq, prost::Message)]
    pub struct FeedHeader {
        #[prost(uint64, optional, tag = "3")]
        pub timestamp: Option<u64>,
    }
    #[derive(Clone, PartialEq, prost::Message)]
    pub struct FeedEntity {
        #[prost(message, optional, tag = "3")]
        pub trip_update: Option<TripUpdate>,
    }
    #[derive(Clone, PartialEq, prost::Message)]
    pub struct TripUpdate {
        #[prost(message, optional, tag = "1")]
        pub trip: Option<TripDescriptor>,
        #[prost(message, repeated, tag = "2")]
        pub stop_time_update: Vec<StopTimeUpdate>,
    }
    #[derive(Clone, PartialEq, prost::Message)]
    pub struct TripDescriptor {
        #[prost(string, optional, tag = "1")]
        pub trip_id: Option<String>,
        #[prost(string, optional, tag = "3")]
        pub start_date: Option<String>,
        #[prost(int32, optional, tag = "4")]
        pub schedule_relationship: Option<i32>,
    }
    #[derive(Clone, PartialEq, prost::Message)]
    pub struct StopTimeUpdate {
        #[prost(uint32, optional, tag = "1")]
        pub stop_sequence: Option<u32>,
        #[prost(message, optional, tag = "2")]
        pub arrival: Option<StopTimeEvent>,
        #[prost(message, optional, tag = "3")]
        pub departure: Option<StopTimeEvent>,
        #[prost(int32, optional, tag = "5")]
        pub schedule_relationship: Option<i32>,
    }
    #[derive(Clone, PartialEq, prost::Message)]
    pub struct StopTimeEvent {
        #[prost(int32, optional, tag = "1")]
        pub delay: Option<i32>,
        #[prost(int64, optional, tag = "2")]
        pub time: Option<i64>,
    }
}

impl Realtime {
    pub fn parse(bytes: &[u8], feed: &Feed) -> Result<Realtime, prost::DecodeError> {
        let msg: pb::FeedMessage = prost::Message::decode(bytes)?;
        let mut rt = Realtime {
            feed_ts: msg.header.and_then(|h| h.timestamp).unwrap_or(0) as i64,
            trips: HashMap::new(),
        };
        for e in msg.entity {
            let Some(tu) = e.trip_update else { continue };
            let Some(td) = tu.trip else { continue };
            let Some(&trip) = td.trip_id.as_ref().and_then(|id| feed.trip_ix.get(id)) else {
                continue;
            };
            let mut stus: Vec<(u16, Option<i64>, i32)> = tu
                .stop_time_update
                .iter()
                .filter_map(|s| {
                    let seq = s.stop_sequence? as u16;
                    if s.schedule_relationship == Some(2) {
                        return None; // NO_DATA
                    }
                    let ev = s.departure.as_ref().or(s.arrival.as_ref())?;
                    Some((seq, ev.time, ev.delay.unwrap_or(0)))
                })
                .collect();
            stus.sort_by_key(|s| s.0);
            rt.trips.insert(
                trip,
                RtTrip {
                    start_date: td.start_date.and_then(|d| d.parse().ok()).unwrap_or(0),
                    canceled: td.schedule_relationship == Some(3),
                    stus,
                },
            );
        }
        Ok(rt)
    }
}

// ---------- loading ----------

fn reader(bytes: &[u8]) -> (csv::Reader<&[u8]>, HashMap<String, usize>) {
    let bytes = bytes.strip_prefix(b"\xEF\xBB\xBF").unwrap_or(bytes);
    let mut r = csv::ReaderBuilder::new().flexible(true).from_reader(bytes);
    let cols = r
        .headers()
        .map(|h| h.iter().enumerate().map(|(i, n)| (n.trim().to_string(), i)).collect())
        .unwrap_or_default();
    (r, cols)
}

fn col<'r>(rec: &'r csv::StringRecord, cols: &HashMap<String, usize>, name: &str) -> &'r str {
    cols.get(name).and_then(|&i| rec.get(i)).unwrap_or("").trim()
}

fn hms(s: &str) -> Option<u32> {
    let mut it = s.trim().split(':').map(|p| p.parse::<u32>().ok());
    Some(it.next()?? * 3600 + it.next()?? * 60 + it.next()??)
}

fn route_style(short: &str, long: &str, kind: Kind) -> (&'static str, &'static str) {
    match (kind, long) {
        (Kind::Rail, l) if l.contains("Expo") => ("#1A5DAD", "#FFFFFF"),
        (Kind::Rail, l) if l.contains("Millennium") => ("#F2C200", "#1B1B1B"),
        (Kind::Rail, l) if l.contains("Canada") => ("#0098C9", "#FFFFFF"),
        (Kind::Rail, _) => ("#1A5DAD", "#FFFFFF"),
        (Kind::Commuter, _) => ("#7B2D8E", "#FFFFFF"),
        (Kind::Ferry, _) => ("#6B5B4E", "#FFFFFF"),
        _ if short.starts_with('R') => ("#2E9D47", "#FFFFFF"),
        _ if short.starts_with('N') => ("#28324A", "#FFFFFF"),
        _ if long.contains("B-Line") || short == "99" => ("#E0761A", "#FFFFFF"),
        _ => ("#2B3440", "#FFFFFF"),
    }
}

/// "2 Macdonald/To Burrard Station" → "Burrard Station"; "Expo Line To Waterfront" → "Waterfront".
fn clean_headsign(raw: &str, r: &Route) -> String {
    let mut s = raw.rsplit('/').next().unwrap_or(raw).trim();
    for prefix in [r.long.as_str(), r.short.as_str()] {
        if let Some(rest) = s.strip_prefix(prefix).filter(|rest| !prefix.is_empty() && rest.starts_with(' ')) {
            s = rest.trim();
        }
    }
    for prefix in ["Northbound ", "Southbound ", "Eastbound ", "Westbound ", "Train ", "To "] {
        s = s.strip_prefix(prefix).unwrap_or(s);
    }
    s.to_string()
}

fn cell(lat: f64, lon: f64) -> (i32, i32) {
    // ~550 m × ~370 m cells at Vancouver's latitude.
    ((lat / 0.005).floor() as i32, (lon / 0.005).floor() as i32)
}

pub fn dist_m(lat1: f64, lon1: f64, lat2: f64, lon2: f64) -> f64 {
    let x = (lon2 - lon1).to_radians() * ((lat1 + lat2) / 2.0).to_radians().cos();
    let y = (lat2 - lat1).to_radians();
    (x * x + y * y).sqrt() * 6_371_000.0
}

impl Feed {
    pub fn load(files: Files) -> Result<Feed, String> {
        let need = |n: &str| files(n).ok_or_else(|| format!("missing {n}"));

        let version = files("feed_info.txt")
            .and_then(|b| {
                let (mut r, c) = reader(b);
                r.records().next()?.ok().map(|rec| col(&rec, &c, "feed_version").to_string())
            })
            .unwrap_or_default();

        // stops
        let b = need("stops.txt")?;
        let (mut r, c) = reader(b);
        let mut stops = Vec::new();
        let mut parents = Vec::new();
        for rec in r.records().flatten() {
            let loc = col(&rec, &c, "location_type");
            if loc != "" && loc != "0" && loc != "1" {
                continue; // entrances, nodes, boarding areas
            }
            let name = col(&rec, &c, "stop_name").to_string();
            stops.push(Stop {
                id: col(&rec, &c, "stop_id").to_string(),
                code: col(&rec, &c, "stop_code").to_string(),
                search: name.to_lowercase(),
                name,
                lat: col(&rec, &c, "stop_lat").parse().unwrap_or(0.0),
                lon: col(&rec, &c, "stop_lon").parse().unwrap_or(0.0),
                parent: None,
                members: vec![],
                routes: vec![],
                place: false,
            });
            parents.push(col(&rec, &c, "parent_station").to_string());
        }
        let stop_ix: HashMap<String, u32> =
            stops.iter().enumerate().map(|(i, s)| (s.id.clone(), i as u32)).collect();
        for (i, p) in parents.iter().enumerate() {
            if let Some(&pi) = stop_ix.get(p) {
                stops[i].parent = Some(pi);
                stops[pi as usize].members.push(i as u32);
            }
        }

        // routes
        let b = need("routes.txt")?;
        let (mut r, c) = reader(b);
        let mut routes = Vec::new();
        let mut route_ix = HashMap::new();
        for rec in r.records().flatten() {
            let kind = match col(&rec, &c, "route_type") {
                "0" | "1" | "2" if col(&rec, &c, "route_short_name") == "WCE" => Kind::Commuter,
                "0" | "1" => Kind::Rail,
                "2" => Kind::Commuter,
                "4" => Kind::Ferry,
                _ => Kind::Bus,
            };
            let short = col(&rec, &c, "route_short_name").trim_start_matches('0').to_string();
            let long = col(&rec, &c, "route_long_name").to_string();
            let (color, text) = route_style(&short, &long, kind);
            route_ix.insert(col(&rec, &c, "route_id").to_string(), routes.len() as u16);
            routes.push(Route { short, long, kind, color, text });
        }

        // services
        let mut services: Vec<Service> = Vec::new();
        let mut service_ix: HashMap<String, u16> = HashMap::new();
        let mut svc = |id: &str, services: &mut Vec<Service>| -> u16 {
            *service_ix.entry(id.to_string()).or_insert_with(|| {
                services.push(Service { days: 0, start: 0, end: 0, add: vec![], remove: vec![] });
                (services.len() - 1) as u16
            })
        };
        if let Some(b) = files("calendar.txt") {
            let (mut r, c) = reader(b);
            for rec in r.records().flatten() {
                let i = svc(col(&rec, &c, "service_id"), &mut services) as usize;
                let days = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"];
                let s = &mut services[i];
                s.days = days.iter().enumerate().fold(0, |m, (bit, d)| {
                    m | if col(&rec, &c, d) == "1" { 1 << bit } else { 0 }
                });
                s.start = col(&rec, &c, "start_date").parse().unwrap_or(0);
                s.end = col(&rec, &c, "end_date").parse().unwrap_or(0);
            }
        }
        if let Some(b) = files("calendar_dates.txt") {
            let (mut r, c) = reader(b);
            for rec in r.records().flatten() {
                let i = svc(col(&rec, &c, "service_id"), &mut services) as usize;
                let d = col(&rec, &c, "date").parse().unwrap_or(0);
                match col(&rec, &c, "exception_type") {
                    "1" => services[i].add.push(d),
                    "2" => services[i].remove.push(d),
                    _ => {}
                }
            }
        }

        // trips
        let b = need("trips.txt")?;
        let (mut r, c) = reader(b);
        let mut trips = Vec::new();
        let mut trip_ix = HashMap::new();
        for rec in r.records().flatten() {
            let Some(&route) = route_ix.get(col(&rec, &c, "route_id")) else { continue };
            let service = svc(col(&rec, &c, "service_id"), &mut services);
            let headsign = clean_headsign(col(&rec, &c, "trip_headsign"), &routes[route as usize]);
            trip_ix.insert(col(&rec, &c, "trip_id").to_string(), trips.len() as u32);
            trips.push(Trip { route, service, headsign });
        }

        // stop_times: keep departures where riders can board and the trip goes on.
        let b = need("stop_times.txt")?;
        let (mut r, c) = reader(b);
        let (ti, si, qi, di, pi) = (
            c["trip_id"],
            c["stop_id"],
            c["stop_sequence"],
            c["departure_time"],
            c.get("pickup_type").copied(),
        );
        let mut rows: Vec<(u32, u32, Dep)> = Vec::new(); // (stop, pickup_ok, dep)
        let mut last_seq: Vec<u16> = vec![0; trips.len()];
        let mut rec = csv::StringRecord::new();
        while r.read_record(&mut rec).unwrap_or(false) {
            let g = |i: usize| rec.get(i).unwrap_or("").trim();
            let (Some(&trip), Some(&stop), Some(t)) =
                (trip_ix.get(g(ti)), stop_ix.get(g(si)), hms(g(di)))
            else {
                continue;
            };
            let seq: u16 = g(qi).parse().unwrap_or(0);
            last_seq[trip as usize] = last_seq[trip as usize].max(seq);
            let pickup = pi.map(|i| g(i) != "1").unwrap_or(true) as u32;
            rows.push((stop, pickup, Dep { t, trip, seq }));
        }
        let mut deps: Vec<Vec<Dep>> = (0..stops.len()).map(|_| Vec::new()).collect();
        let mut route_sets: Vec<Vec<u16>> = (0..stops.len()).map(|_| Vec::new()).collect();
        for (stop, pickup, d) in rows {
            if pickup == 0 || d.seq == last_seq[d.trip as usize] {
                continue;
            }
            deps[stop as usize].push(d);
            route_sets[stop as usize].push(trips[d.trip as usize].route);
        }
        for d in &mut deps {
            d.sort_by_key(|d| d.t);
            d.shrink_to_fit();
        }

        // places: stations, and stops outside stations that have departures
        let mut grid: HashMap<(i32, i32), Vec<u32>> = HashMap::new();
        for i in 0..stops.len() {
            let s = &stops[i];
            let is_station = !s.members.is_empty();
            if s.parent.is_some() || (!is_station && deps[i].is_empty()) {
                continue;
            }
            if !is_station {
                stops[i].members.push(i as u32);
            }
            let mut rs: Vec<u16> = stops[i]
                .members
                .iter()
                .flat_map(|&m| route_sets[m as usize].iter().copied())
                .collect();
            rs.sort_unstable();
            rs.dedup();
            if rs.is_empty() {
                continue;
            }
            stops[i].routes = rs;
            stops[i].place = true;
            grid.entry(cell(stops[i].lat, stops[i].lon)).or_default().push(i as u32);
        }

        Ok(Feed { version, stops, stop_ix, routes, trips, trip_ix, services, deps, grid })
    }

    pub fn load_zip(bytes: &[u8]) -> Result<Feed, String> {
        let mut z = zip::ZipArchive::new(std::io::Cursor::new(bytes)).map_err(|e| e.to_string())?;
        let mut files: HashMap<String, Vec<u8>> = HashMap::new();
        for i in 0..z.len() {
            let mut f = z.by_index(i).map_err(|e| e.to_string())?;
            let mut buf = Vec::with_capacity(f.size() as usize);
            std::io::Read::read_to_end(&mut f, &mut buf).map_err(|e| e.to_string())?;
            let name = f.name().map_err(|e| e.to_string())?.rsplit('/').next().unwrap_or("").to_string();
            files.insert(name, buf);
        }
        Feed::load(&|n| files.get(n).map(|v| v.as_slice()))
    }

    pub fn kind(&self, place: u32) -> Kind {
        let rs = &self.stops[place as usize].routes;
        rs.iter().map(|&r| self.routes[r as usize].kind).find(|k| *k != Kind::Bus).unwrap_or(Kind::Bus)
    }

    fn active(&self, service: u16, date: NaiveDate) -> bool {
        let s = &self.services[service as usize];
        let d = ymd(date);
        if s.remove.contains(&d) {
            return false;
        }
        if s.add.contains(&d) {
            return true;
        }
        s.start <= d && d <= s.end && s.days & (1 << date.weekday().num_days_from_monday()) != 0
    }

    /// Places within `radius` metres, nearest first.
    pub fn near(&self, lat: f64, lon: f64, radius: f64) -> Vec<(u32, f64)> {
        let (ci, cj) = cell(lat, lon);
        let span = (radius / 370.0).ceil() as i32;
        let mut out: Vec<(u32, f64)> = Vec::new();
        for i in ci - span..=ci + span {
            for j in cj - span..=cj + span {
                for &p in self.grid.get(&(i, j)).into_iter().flatten() {
                    let s = &self.stops[p as usize];
                    let d = dist_m(lat, lon, s.lat, s.lon);
                    if d <= radius {
                        out.push((p, d));
                    }
                }
            }
        }
        out.sort_by(|a, b| a.1.total_cmp(&b.1));
        out
    }

    /// Upcoming departures from one platform between `now` and `now + window`.
    pub fn departures(&self, platform: u32, now: DateTime<FixedOffset>, window: i64, rt: &Realtime) -> Vec<Departure> {
        let list = &self.deps[platform as usize];
        let today = now.date_naive();
        let mut out = Vec::new();
        for day in [today - Duration::days(1), today] {
            let base = midnight(day);
            let from = now.timestamp() - base - 30 * 60; // slack for late buses
            let to = now.timestamp() - base + window;
            if to < 0 {
                continue;
            }
            let start = list.partition_point(|d| (d.t as i64) < from);
            for d in &list[start..] {
                if d.t as i64 > to {
                    break;
                }
                let trip = &self.trips[d.trip as usize];
                if !self.active(trip.service, day) {
                    continue;
                }
                let sched = base + d.t as i64;
                let (t, live) = match rt.trips.get(&d.trip).filter(|r| r.start_date == 0 || r.start_date == ymd(day)) {
                    Some(r) => match estimate(r, d.seq, sched) {
                        // TransLink sometimes predicts a later trip of the same bus an hour early.
                        Some(t) if t < sched - 15 * 60 => (sched, false),
                        Some(t) => (t, true),
                        None => continue, // cancelled, or the bus already passed this stop
                    },
                    None => (sched, false),
                };
                if t < now.timestamp() - 20 || t > now.timestamp() + window {
                    continue;
                }
                out.push(Departure { trip: d.trip, t, sched, live });
            }
        }
        out.sort_by_key(|d| d.t);
        out
    }
}

pub struct Departure {
    pub trip: u32,
    pub t: i64,
    pub sched: i64,
    pub live: bool,
}

fn estimate(r: &RtTrip, seq: u16, sched: i64) -> Option<i64> {
    if r.canceled {
        return None;
    }
    let first = r.stus.first()?;
    if seq < first.0 {
        return None; // updates start after this stop: the vehicle is past it
    }
    let i = r.stus.partition_point(|s| s.0 <= seq) - 1;
    let (s_seq, time, delay) = r.stus[i];
    Some(match time {
        Some(t) if s_seq == seq => t,
        _ => sched + delay as i64,
    })
}

pub fn ymd(d: NaiveDate) -> u32 {
    d.year() as u32 * 10000 + d.month() * 100 + d.day()
}

/// British Columbia has stayed on UTC−7 all year since 2026-11-01 (permanent daylight time).
/// A fixed offset avoids trusting a bundled tz database that may predate that change.
pub fn tz() -> FixedOffset {
    FixedOffset::west_opt(7 * 3600).unwrap()
}

pub fn local_now() -> DateTime<FixedOffset> {
    chrono::Utc::now().with_timezone(&tz())
}

/// Unix time of local midnight for a service day.
pub fn midnight(d: NaiveDate) -> i64 {
    d.and_hms_opt(0, 0, 0).unwrap().and_local_timezone(tz()).unwrap().timestamp()
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::TimeZone;

    fn feed() -> Feed {
        let files: HashMap<&str, &str> = HashMap::from([
            ("stops.txt", "stop_id,stop_code,stop_name,stop_lat,stop_lon,location_type,parent_station\n\
                S,,Main Station,49.0,-123.0,1,\nP1,61001,Main Station @ Platform 1,49.0,-123.0,0,S\n\
                A,50001,Westbound Davie St,49.001,-123.0,0,\nB,50002,End,49.01,-123.0,0,\n"),
            ("routes.txt", "route_id,route_short_name,route_long_name,route_type\nR1,002,Macdonald,3\nR2,,Expo Line,1\n"),
            ("calendar.txt", "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\n\
                WK,1,1,1,1,1,0,0,20261201,20261231\n"),
            ("calendar_dates.txt", "service_id,date,exception_type\nWK,20261225,2\n"),
            ("trips.txt", "route_id,service_id,trip_id,trip_headsign\nR1,WK,T1,2 Macdonald/To Burrard Station\nR1,WK,T2,2 Macdonald/To Burrard Station\nR2,WK,T3,Expo Line To Waterfront\n"),
            ("stop_times.txt", "trip_id,arrival_time,departure_time,stop_id,stop_sequence\n\
                T1, 8:00:00, 8:00:00,A,1\nT1, 8:10:00, 8:10:00,B,2\n\
                T2,24:30:00,24:30:00,A,1\nT2,24:40:00,24:40:00,B,2\n\
                T3, 8:05:00, 8:05:00,P1,1\nT3, 8:15:00, 8:15:00,B,2\n"),
        ]);
        Feed::load(&|n| files.get(n).map(|s| s.as_bytes())).unwrap()
    }

    fn at(y: i32, m: u32, d: u32, h: u32, min: u32) -> DateTime<FixedOffset> {
        tz().with_ymd_and_hms(y, m, d, h, min, 0).unwrap()
    }

    #[test]
    fn schedule_realtime_and_places() {
        let f = feed();
        let a = f.stop_ix["A"];
        let none = Realtime::default();
        // Thursday 2026-12-17 07:55: T1 at 08:00, headsign stripped of the route number.
        let d = f.departures(a, at(2026, 12, 17, 7, 55), 3600, &none);
        assert_eq!(d.len(), 1);
        assert_eq!(f.trips[d[0].trip as usize].headsign, "Burrard Station");
        assert_eq!(f.trips[f.trip_ix["T3"] as usize].headsign, "Waterfront");
        assert_eq!(f.routes[0].short, "2");
        // Removed by calendar_dates on Christmas.
        assert!(f.departures(a, at(2026, 12, 25, 7, 55), 3600, &none).is_empty());
        // 24:30 on Thursday's service runs at 00:30 Friday.
        let d = f.departures(a, at(2026, 12, 18, 0, 20), 3600, &none);
        assert_eq!(d.len(), 1);
        assert_eq!(d[0].t - midnight(NaiveDate::from_ymd_opt(2026, 12, 18).unwrap()), 30 * 60);
        // Service days start at midnight UTC−7 (BC's permanent daylight time).
        let d17 = NaiveDate::from_ymd_opt(2026, 12, 17).unwrap();
        assert_eq!(midnight(d17) - d17.and_hms_opt(0, 0, 0).unwrap().and_utc().timestamp(), 7 * 3600);
        // Last stop of a trip is not a departure.
        assert!(f.deps[f.stop_ix["B"] as usize].is_empty());
        // Realtime: delay propagates; a vehicle past the stop disappears.
        let t1 = f.trip_ix["T1"];
        let mut rt = Realtime::default();
        rt.trips.insert(t1, RtTrip { start_date: 20261217, canceled: false, stus: vec![(1, None, 120)] });
        let d = f.departures(a, at(2026, 12, 17, 7, 55), 3600, &rt);
        assert!(d[0].live && d[0].t - d[0].sched == 120);
        rt.trips.insert(t1, RtTrip { start_date: 20261217, canceled: false, stus: vec![(2, Some(0), 0)] });
        assert!(f.departures(a, at(2026, 12, 17, 7, 55), 3600, &rt).is_empty());
        // The station is the place; its platform is a member and not a place itself.
        let s = f.stop_ix["S"] as usize;
        assert!(f.stops[s].place && !f.stops[f.stop_ix["P1"] as usize].place);
        assert!(f.kind(s as u32) == Kind::Rail);
        let near = f.near(49.0, -123.0, 500.0);
        assert_eq!(near.iter().map(|n| f.stops[n.0 as usize].id.as_str()).collect::<Vec<_>>(), ["S", "A"]);
    }
}
