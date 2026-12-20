import CoreLocation
import Foundation
import MapKit
import Observation
import SwiftUI // MapCamera

// MARK: API types (SPEC "API")

struct Dep: Codable, Hashable {
    let t: Int
    let live: Bool
    let delay: Int?
}

struct StopInfo: Codable, Hashable {
    let id: String
    let code: String?
    let name: String
    let lat: Double
    let lon: Double
    let kind: String
    var dist: Int?
    var routes: [String]?
}

struct Line: Codable, Hashable, Identifiable {
    let route: String
    let long: String
    let kind: String
    let color: String
    let text: String
    let headsign: String
    let deps: [Dep]
    let stop: StopInfo?
    var id: String { "\(stop?.id ?? "")|\(route)|\(headsign)" }
}

struct NearbyResponse: Codable {
    let now: Int
    let live: Int
    let lines: [Line]
    let stops: [StopInfo]
}

struct StopResponse: Codable {
    let now: Int
    let live: Int
    let stop: StopInfo
    let lines: [Line]
}

struct SearchResponse: Codable { let stops: [StopInfo] }

/// A map pin from `/api/stops`: `[id, name, lat, lon, kind]`.
struct Pin: Decodable, Identifiable, Hashable {
    let id: String, name: String, lat: Double, lon: Double, kind: String
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        id = try c.decode(String.self); name = try c.decode(String.self)
        lat = try c.decode(Double.self); lon = try c.decode(Double.self); kind = try c.decode(String.self)
    }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    var isBus: Bool { kind == "bus" }
}

struct PinsResponse: Decodable { let stops: [Pin] }

enum Route: Hashable, Codable {
    case stop(String)
    case search
}

// MARK: Pure helpers (unit-tested)

/// *Send feedback…* (SPEC "Feedback"): room to write, then the app and system. Never location, stops or anything else.
enum Feedback {
    static let support = "support@borodutch.com"

    static func mail(platform: String, version: String, build: String, os: String, device: String, language: String)
        -> (subject: String, body: String, url: String, text: String) {
        let subject = "Raincity Transit feedback (\(platform) \(version))"
        let details = [("App", "Raincity Transit \(platform) \(version) (\(build))"), ("System", os), ("Device", device), ("Language", language)]
            .filter { !$0.1.isEmpty }.map { "\($0.0): \($0.1)\n" }.joined()
        let body = "\n\n--\n" + details
        // mailto (RFC 6068): everything but the unreserved characters percent-encoded, CRLF line breaks.
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "" }
        let url = "mailto:\(support)?subject=\(enc(subject))&body=\(enc(body.replacingOccurrences(of: "\n", with: "\r\n")))"
        return (subject, body, url, "To: \(support)\nSubject: \(subject)\n\n\(details)")
    }
}


enum Fmt {
    static let directions = ["Northbound", "Southbound", "Eastbound", "Westbound"]

    /// "Northbound Burrard St @ Robson St" → ("Burrard St @ Robson St", "Northbound")
    static func splitDirection(_ name: String) -> (name: String, direction: String?) {
        for d in directions where name.hasPrefix(d + " ") {
            return (String(name.dropFirst(d.count + 1)), d)
        }
        return (name, nil)
    }

    static func arrow(_ direction: String?) -> String? {
        switch direction {
        case "Northbound": "arrow.up"
        case "Southbound": "arrow.down"
        case "Eastbound": "arrow.right"
        case "Westbound": "arrow.left"
        default: nil
        }
    }

    /// Header line: "Near Howe St & W Georgia St".
    static func near(_ stopName: String) -> String {
        // "Commercial-Broadway Station @ Bay 5" → "Commercial-Broadway Station"
        "Near " + splitDirection(stopName).name
            .replacingOccurrences(of: #" Station @ .*"#, with: " Station", options: .regularExpression)
            .replacingOccurrences(of: " @ ", with: " & ")
    }

    /// GTFS headsigns sometimes repeat the direction: "Northbound To Lonsdale Quay", "Train To Mission".
    static func headsign(_ h: String) -> String {
        var s = splitDirection(h).name
        for p in ["Train To ", "To "] where s.hasPrefix(p) { s = String(s.dropFirst(p.count)) }
        return s
    }

    /// Badge label: rail uses the short line name.
    static func badge(_ route: String) -> String {
        switch route {
        case "West Coast Express": "WCE"
        default: route.hasSuffix(" Line") ? String(route.dropLast(5)) : route
        }
    }

    static func distance(_ m: Int) -> String {
        m < 1000 ? "\(m) m" : String(format: "%.1f km", Double(m) / 1000)
    }

    /// Whole minutes until `t` on the server clock; nil once it has left.
    static func minutes(_ t: Int, serverNow: Double) -> Int? {
        let m = Int(((Double(t) - serverNow) / 60).rounded())
        return m < 0 ? nil : m
    }
}

/// Its own id, so the same text shown again restarts the timer.
struct ToastMessage: Equatable {
    let text: String
    let id = UUID()
}

// MARK: Model

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    let base: URL = {
        #if DEBUG
        if let s = UserDefaults.standard.string(forKey: "api"), let u = URL(string: s) { return u }
        #endif
        return URL(string: "https://raincitytransit.com")!
    }()

    // Navigation lives here, above every layout, so rotation, split view and folding keep it.
    var path: [Route] = [] {
        // Leaving search by Back: the next map opens on the rider again (SPEC "Map + search").
        didSet { if oldValue.contains(.search) && !path.contains(.search) { mapCamera = nil } }
    }
    var query = ""
    var focusSearch = false // one-shot: the Nearby search field opens search with the keyboard up
    /// Where the map was last left, and the stop selected then: a map made anew (folding a Duo, a split view
    /// crossing compact/regular width) opens there instead of on the rider.
    var mapCamera: MapCamera?
    var mapStop: String?

    var nearby: NearbyResponse?
    var nearbyFresh = false
    /// server clock - device clock, seconds
    var offset: Double = 0
    var stops: [String: StopResponse] = [:]
    var pins: [Pin] = []
    var hints: [String: StopInfo] = [:]

    /// A short message over the app (Send feedback's clipboard fallback); clears itself.
    var toast: ToastMessage?
    var auth: CLAuthorizationStatus = .notDetermined
    var location: CLLocation?
    private var fetchedAt: CLLocation?
    private let loc = LocationProvider()
    private let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]

    var serverNow: Double { Date().timeIntervalSince1970 + offset }
    var selectedStop: String? {
        if case .stop(let id) = path.last { return id }
        return nil
    }
    var locationOff: Bool { auth == .denied || auth == .restricted }

    init() {
        // Last result, decoded before the first frame; its clock offset comes from when it was saved.
        let file = cache.appending(path: "nearby.json")
        if let d = try? Data(contentsOf: file), let r = try? JSONDecoder().decode(NearbyResponse.self, from: d),
           let saved = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
            nearby = r
            offset = Double(r.now) - saved.timeIntervalSince1970
        }
        loc.onAuth = { [weak self] s in self?.authChanged(s) }
        loc.onLocation = { [weak self] l in self?.moved(l) }
        auth = loc.manager.authorizationStatus
        #if DEBUG
        let d = UserDefaults.standard
        if let id = d.string(forKey: "stop") { path = [.stop(id)] }
        if let q = d.string(forKey: "search") { query = q; path = [.search] + path }
        #endif
        authChanged(auth)
    }

    func requestLocation() { loc.manager.requestWhenInUseAuthorization() }

    func startLocation() { if auth == .authorizedWhenInUse || auth == .authorizedAlways { loc.manager.startUpdatingLocation() } }
    func stopLocation() { loc.manager.stopUpdatingLocation() }

    private func authChanged(_ s: CLAuthorizationStatus) {
        auth = s
        guard s == .authorizedWhenInUse || s == .authorizedAlways else { return }
        // Coarse/last-known fix first, then refine.
        if let l = loc.manager.location, -l.timestamp.timeIntervalSinceNow < 600 { moved(l) }
        loc.manager.startUpdatingLocation()
    }

    private func moved(_ l: CLLocation) {
        location = l
        if let f = fetchedAt, f.distance(from: l) < 75 { return }
        Task { await refreshNearby() }
    }

    // MARK: Network

    private func get<T: Decodable>(_ path: String, _ items: [URLQueryItem] = []) async throws -> (T, Data) {
        var c = URLComponents(url: base.appending(path: path), resolvingAgainstBaseURL: false)!
        if !items.isEmpty { c.queryItems = items }
        let (data, res) = try await URLSession.shared.data(from: c.url!)
        guard (res as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return (try JSONDecoder().decode(T.self, from: data), data)
    }

    private func coords(_ l: CLLocation) -> [URLQueryItem] {
        [.init(name: "lat", value: String(format: "%.5f", l.coordinate.latitude)),
         .init(name: "lon", value: String(format: "%.5f", l.coordinate.longitude))]
    }

    private var loadingNearby = false

    /// One request at a time: launch fires auth, location and the view's refresh loop together.
    func refreshNearby() async {
        guard let l = location, !loadingNearby else { return }
        loadingNearby = true
        defer { loadingNearby = false }
        do {
            let (r, data): (NearbyResponse, Data) = try await get("api/nearby", coords(l))
            fetchedAt = l
            offset = Double(r.now) - Date().timeIntervalSince1970
            nearby = r
            nearbyFresh = true
            try? data.write(to: cache.appending(path: "nearby.json"), options: .atomic)
        } catch {}
    }

    func refreshStop(_ id: String) async {
        do {
            let (r, _): (StopResponse, Data) = try await get("api/stops/\(id)")
            offset = Double(r.now) - Date().timeIntervalSince1970
            stops[id] = r
        } catch {}
    }

    func search(_ q: String) async -> [StopInfo]? {
        var items = [URLQueryItem(name: "q", value: q)]
        if let l = location { items += coords(l) }
        return try? (await get("api/search", items) as (SearchResponse, Data)).0.stops
    }

    /// `/api/stops` cached on disk with its ETag; loaded once per launch.
    func loadPins() async {
        guard pins.isEmpty else { return }
        let file = cache.appending(path: "stops.json"), tagFile = cache.appending(path: "stops.etag")
        if let d = try? Data(contentsOf: file), let r = try? JSONDecoder().decode(PinsResponse.self, from: d) { pins = r.stops }
        var req = URLRequest(url: base.appending(path: "api/stops"))
        if !pins.isEmpty, let tag = try? String(contentsOf: tagFile, encoding: .utf8) { req.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, res) = try? await URLSession.shared.data(for: req), let http = res as? HTTPURLResponse,
              http.statusCode == 200, let r = try? JSONDecoder().decode(PinsResponse.self, from: data) else { return }
        pins = r.stops
        try? data.write(to: file, options: .atomic)
        try? (http.value(forHTTPHeaderField: "ETag") ?? "").write(to: tagFile, atomically: true, encoding: .utf8)
    }

    // MARK: Navigation

    func open(_ stop: StopInfo) {
        hints[stop.id] = stop
        open(stop.id)
    }

    /// Opens a stop; a stop already on top is replaced so map taps don't build a deep stack.
    func open(_ id: String) {
        if selectedStop != nil { path.removeLast() }
        path.append(.stop(id))
    }

    func openURL(_ url: URL) {
        // https://raincitytransit.com/s/{id} or raincity://s/{id}
        let parts = ([url.host ?? ""] + url.pathComponents).filter { $0 != "/" && !$0.isEmpty && !$0.contains(".") }
        if parts.count >= 2, parts[parts.count - 2] == "s" { path = [.stop(parts.last!)] }
    }
}

/// CLLocationManager delegate shim; the model stays a plain @Observable class.
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    let manager = CLLocationManager()
    var onAuth: (@MainActor (CLAuthorizationStatus) -> Void)?
    var onLocation: (@MainActor (CLLocation) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 20
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let s = m.authorizationStatus
        Task { @MainActor in self.onAuth?(s) }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        Task { @MainActor in self.onLocation?(l) }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}

