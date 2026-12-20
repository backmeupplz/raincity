import MapKit
import SwiftUI

let attribution = "Route and arrival data used in this product or service is provided by permission of TransLink."

// MARK: Home

/// Nearby list, or the map + search when location is off (compact) / search results (wide).
struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.locationOff {
                SearchView(root: true)
            } else {
                NearbyView()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct NearbyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.wide) private var wide
    @Environment(\.dynamicTypeSize) private var dts
    /// Accessibility text sizes: the header scrolls with the list, or it fills a landscape phone or a Duo by itself.
    private var headerInList: Bool { dts.isAccessibilitySize && model.nearby?.lines.isEmpty == false }

    var body: some View {
        VStack(spacing: 0) {
            if !headerInList {
                header
                Rectangle().fill(Color.line).frame(height: 1)
            }
            content
        }
        .background(Color.surface)
        // Refresh every 20 s while visible; restarts (and refreshes) on return to the foreground.
        .task(id: phase == .active) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await model.refreshNearby()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Wordmark()
                Spacer(minLength: 8)
                FeedbackButton()
                // Wide layouts already show the map beside the list.
                if !wide {
                    Button { model.path.append(.search) } label: {
                        Image(systemName: "map").font(.system(size: 20)).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .foregroundStyle(Color.ink)
                    .accessibilityLabel("Map")
                    .accessibilityIdentifier("map")
                }
            }
            .frame(minHeight: 44)
            // Looks like the search field; opens the search screen with the keyboard up.
            Button { model.focusSearch = true; model.path.append(.search) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    Text("Stop name, number or route").font(.ah(17)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.muted)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Search stops")
            .accessibilityIdentifier("search")
            .padding(.bottom, 8)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(status).font(.ah(14, relativeTo: .subheadline)).foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    private var status: String {
        guard let n = model.nearby else {
            return model.auth == .notDetermined ? "Departures from the stops around you" : "Finding your location…"
        }
        guard let first = n.stops.first else { return model.nearbyFresh ? "Nothing within 1.5 km" : "Updating…" }
        let near = Fmt.near(first.name)
        guard model.nearbyFresh else { return near + " · Updating…" }
        guard n.live > 0 else { return near + " · Scheduled times" }
        let age = max(0, Int(model.serverNow) - n.live)
        return near + " · Live · updated " + (age < 60 ? "\(age) s ago" : "\(age / 60) min ago")
    }

    @ViewBuilder private var content: some View {
        if model.auth == .notDetermined && model.nearby == nil {
            LocationPrompt()
        } else if let n = model.nearby {
            if n.lines.isEmpty {
                EmptyNearby()
            } else {
                List {
                    if headerInList {
                        header.listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparatorTint(.line)
                            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                    }
                    ForEach(n.lines) { line in
                        Button { model.open(line.stop!) } label: { LineRow(line: line, showStop: true) }
                            .accessibilityIdentifier("line")
                            .listRowSelected(model.selectedStop == line.stop?.id && wide)
                    }
                    Attribution()
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { await model.refreshNearby() }
                .opacity(model.nearbyFresh ? 1 : 0.55)
                .modifier(Fade(value: n.now))
            }
        } else {
            // Waiting for the first fix with nothing cached: quiet placeholder rows, never a spinner.
            List {
                ForEach(0..<7, id: \.self) { _ in PlaceholderRow().listRowSelected(false) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .accessibilityHidden(true)
        }
    }
}

struct Wordmark: View {
    var body: some View {
        HStack(spacing: 8) {
            Image("Mark").resizable().frame(width: 26, height: 26).accessibilityHidden(true)
            Text("Raincity").font(.ah(26, .bold, relativeTo: .title)).lineLimit(1).minimumScaleFactor(0.5) // beside the header buttons at large sizes
        }
    }
}

struct LocationPrompt: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        // Scrolls when it doesn't fit: the largest text sizes on a landscape phone or the Duo's cover display.
        ViewThatFits(in: .vertical) { content; ScrollView { content } }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("See when the next bus, SkyTrain or SeaBus leaves from the stops around you.")
                .font(.ah(22, .semibold, relativeTo: .title2))
                .fixedSize(horizontal: false, vertical: true)
            Button { model.requestLocation() } label: {
                Text("Use my location").font(.ah(17, .bold)).frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.ink, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(Color.surface)
            }
            Button { model.path.append(.search) } label: {
                Text("Browse the map").font(.ah(17, .semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }
            .foregroundStyle(Color.accent)
            Spacer()
            Attribution().padding(.bottom, 8)
        }
        .padding(.horizontal, 16)
        .padding(.top, 28)
    }
}

struct EmptyNearby: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ViewThatFits(in: .vertical) { content; ScrollView { content } }
    }

    private var content: some View {
        VStack(spacing: 16) {
            Spacer()
            Text("No stops near you").font(.ah(22, .bold, relativeTo: .title2))
            Text("Raincity covers Metro Vancouver.").font(.ah(15)).foregroundStyle(Color.muted)
            Button { model.path.append(.search) } label: {
                Text("Open the map").font(.ah(17, .bold)).padding(.horizontal, 24).frame(minHeight: 48)
                    .background(Color.ink, in: RoundedRectangle(cornerRadius: 12)).foregroundStyle(Color.surface)
            }
            Spacer()
            Attribution().padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity)
    }
}

struct Attribution: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(attribution)
            Text("[Send feedback](raincity://feedback) · [Privacy](https://raincitytransit.com/privacy) · [Source code](https://git.borodutch.com/backmeupplz/raincity) (MIT)")
                .tint(Color.accent)
                .environment(\.openURL, OpenURLAction { url in
                    guard url.absoluteString == "raincity://feedback" else { return .systemAction }
                    model.sendFeedback()
                    return .handled
                })
        }
            .font(.ah(12, relativeTo: .caption)).foregroundStyle(Color.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 20)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(.init(top: 0, leading: 16, bottom: 0, trailing: 16))
    }
}

// MARK: Line row (SPEC "Line row")

struct LineRow: View {
    @Environment(AppModel.self) private var model
    let line: Line
    var showStop = false
    var count = 3

    @Environment(\.dynamicTypeSize) private var dts
    @ScaledMetric(relativeTo: .headline) private var badgeColumn: CGFloat = 80

    var body: some View {
        // Accessibility text sizes stack the row so nothing truncates; rows grow instead.
        Group {
            if dts.isAccessibilitySize {
                TimelineView(.periodic(from: .now, by: 10)) { _ in
                    let m = mins
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Badge(line: line); Spacer(minLength: 12); Times(deps: Array(m.prefix(1)), count: 1) }
                        titles(limit: nil)
                        if m.count > 1 {
                            Text("Then " + m.dropFirst().prefix(count - 1).map { "\($0.min)" }.joined(separator: ", ") + " min")
                                .font(.ah(13, .medium, relativeTo: .footnote)).monospacedDigit().foregroundStyle(Color.muted)
                        }
                    }
                    .padding(.vertical, 10)
                }
            } else {
                HStack(spacing: 12) {
                    // Fixed badge column so headsigns line up between "2" and "Millennium".
                    Badge(line: line).frame(width: badgeColumn, alignment: .leading)
                    titles(limit: 1).frame(maxWidth: .infinity, alignment: .leading)
                    times
                }
            }
        }
        .frame(minHeight: 72)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func titles(limit: Int?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(Fmt.headsign(line.headsign)).font(.ah(17, .semibold, relativeTo: .headline)).lineLimit(limit)
            if showStop, let s = line.stop { stopLine(s, limit: limit) }
            else if line.kind != "bus" { Text(line.long == line.route ? kindName : line.long).font(.ah(13, relativeTo: .footnote)).foregroundStyle(Color.muted).lineLimit(limit) }
        }
    }

    private var mins: [(min: Int, live: Bool)] {
        line.deps.prefix(count + 4).compactMap { d in Fmt.minutes(d.t, serverNow: model.serverNow).map { ($0, d.live) } }
    }

    private var times: some View {
        TimelineView(.periodic(from: .now, by: 10)) { _ in Times(deps: mins, count: count) }
    }

    private var kindName: String {
        switch line.kind { case "rail": "SkyTrain · scheduled"; case "ferry": "Scheduled"; default: "Scheduled" }
    }

    private func stopLine(_ s: StopInfo, limit: Int?) -> some View {
        let (name, dir) = Fmt.splitDirection(s.name)
        let dist = s.dist.map { " · " + Fmt.distance($0) } ?? ""
        return HStack(spacing: 4) {
            if let a = Fmt.arrow(dir) { Image(systemName: a).font(.caption2.bold()).accessibilityLabel(dir ?? "") }
            Text(name + dist).lineLimit(limit)
        }
        .font(.ah(13, relativeTo: .footnote))
        .foregroundStyle(Color.muted)
    }
}

struct Badge: View {
    let line: Line
    var body: some View {
        // Rail names ("Millennium") get a smaller size so every badge fits the 80 pt column.
        Text(Fmt.badge(line.route))
            .font(.ah(line.kind == "bus" ? 17 : 13, .bold, relativeTo: .headline))
            .lineLimit(1)
            .padding(.horizontal, line.kind == "bus" ? 8 : 6)
            .frame(minWidth: 44, minHeight: 32)
            .fixedSize()
            .background(Color(hex: line.color), in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(Color(hex: line.text))
            .accessibilityLabel(line.kind == "bus" ? "Route \(line.route)" : line.route)
    }
}

/// First departure big, the rest small. Live = accent + static signal glyph.
struct Times: View {
    @ScaledMetric(relativeTo: .title) private var glyph: CGFloat = 12
    let deps: [(min: Int, live: Bool)]
    let count: Int

    var body: some View {
        if let first = deps.first {
            let rest = deps.dropFirst().prefix(count - 1)
            VStack(alignment: .trailing, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if first.live { LiveGlyph().frame(width: glyph, height: glyph).accessibilityLabel("Live") }
                    Text(first.min < 1 ? "Now" : "\(first.min)")
                        .font(.ah(28, .bold, relativeTo: .title)).monospacedDigit()
                }
                .foregroundStyle(first.live ? Color.accent : Color.ink)
                if first.min >= 1 {
                    Text("min").font(.ah(12, .semibold, relativeTo: .caption)).foregroundStyle(first.live ? Color.accent : Color.ink)
                        .padding(.top, -5)
                }
                if !rest.isEmpty {
                    Text(rest.map { "\($0.min)" }.joined(separator: ", ") + " min")
                        .font(.ah(13, .medium, relativeTo: .footnote)).monospacedDigit()
                        .foregroundStyle(Color.muted)
                        .lineLimit(1)
                        .padding(.top, 1)
                }
            }
            .padding(.vertical, 6)
            .fixedSize()
        } else {
            Text("No more today").font(.ah(13, relativeTo: .footnote)).foregroundStyle(Color.muted)
        }
    }
}

/// Two short arcs, like a signal. Static: no pulsing.
struct LiveGlyph: View {
    var body: some View {
        Canvas { c, size in
            let o = CGPoint(x: 1, y: size.height - 1)
            for r in [size.width * 0.5, size.width * 0.95] {
                var p = Path()
                p.addArc(center: o, radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
                c.stroke(p, with: .foreground, style: .init(lineWidth: 2, lineCap: .round))
            }
        }
    }
}

extension View {
    func listRowSelected(_ on: Bool) -> some View {
        listRowBackground(on ? Color.line.opacity(0.7) : Color.clear)
            .listRowSeparatorTint(.line)
            .listRowInsets(.init(top: 0, leading: 16, bottom: 0, trailing: 16))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .alignmentGuide(.listRowSeparatorTrailing) { d in d.width }
    }
}

struct PlaceholderRow: View {
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8).fill(Color.line).frame(width: 44, height: 32)
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(Color.line).frame(width: 150, height: 12)
                Capsule().fill(Color.line.opacity(0.7)).frame(width: 110, height: 9)
            }
            Spacer()
            RoundedRectangle(cornerRadius: 6).fill(Color.line).frame(width: 30, height: 26)
        }
        .frame(minHeight: 72)
    }
}

// MARK: Stop

struct StopView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    let id: String

    private var info: StopInfo? { model.stops[id]?.stop ?? model.hints[id] ?? model.nearby?.stops.first { $0.id == id } }
    /// Until the stop loads, show what Nearby already knows about it.
    private var lines: [Line]? {
        model.stops[id]?.lines ?? model.nearby?.lines.filter { $0.stop?.id == id }.nilIfEmpty
    }

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 4) {
                Text(info.map { Fmt.splitDirection($0.name).name } ?? " ").font(.ah(26, .bold, relativeTo: .title))
                    .accessibilityIdentifier("stopTitle")
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(.ah(15, relativeTo: .subheadline)).foregroundStyle(Color.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 12)
            .listRowSeparator(.hidden, edges: .top)
            .listRowSelected(false)
            if let lines {
                ForEach(lines) { LineRow(line: $0, count: 5).listRowSelected(false) }
                if lines.isEmpty {
                    Text("No departures in the next 3 hours.").font(.ah(15)).foregroundStyle(Color.muted)
                        .frame(minHeight: 72).listRowSelected(false)
                }
            }
            Attribution()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.surface)
        .refreshable { await model.refreshStop(id) }
        .modifier(Fade(value: model.stops[id]?.now ?? 0))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.surface, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: URL(string: "https://raincitytransit.com/s/\(id)")!) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share stop")
            }
        }
        .task(id: phase == .active) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await model.refreshStop(id)
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    private var subtitle: String {
        guard let s = info else { return " " }
        let dir = Fmt.splitDirection(s.name).direction.map { " · \($0)" } ?? ""
        if s.kind == "bus" { return "Stop \(s.code ?? s.id)" + dir }
        return (s.routes ?? []).map(Fmt.badge).joined(separator: " · ")
    }
}

extension Array {
    var nilIfEmpty: Self? { isEmpty ? nil : self }
}

// MARK: Search + map

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.wide) private var wide
    var root = false
    @State private var results: [StopInfo]?
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        ZStack(alignment: .top) {
            if wide {
                Color.surface.ignoresSafeArea()
            } else {
                StopsMap().ignoresSafeArea()
            }
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    field
                    if model.locationOff { LocationBanner() }
                }
                .padding(.horizontal, wide ? 16 : 12)
                .padding(.top, 8)
                .padding(.bottom, 8)
                .background { if wide || !model.query.isEmpty { Color.surface.ignoresSafeArea() } }
                if !model.query.isEmpty {
                    resultsList
                } else if wide {
                    Text("Search by stop name, 5-digit stop number or route, or pick a stop on the map.")
                        .font(.ah(15)).foregroundStyle(Color.muted).padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer()
                    Attribution().padding(.horizontal, 16)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { if model.focusSearch { model.focusSearch = false; focused = true } }
        .task(id: model.query) {
            let q = model.query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { results = nil; return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let r = await model.search(q), !Task.isCancelled else { return }
            results = r
        }
    }

    private var field: some View {
        @Bindable var model = model
        return HStack(spacing: 8) {
            if !root {
                Button { model.path.removeLast() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).frame(width: 32, height: 44)
                }
                .foregroundStyle(Color.ink)
                .accessibilityLabel("Back")
                .padding(.leading, -4)
            } else {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.muted)
            }
            TextField("Stop name, number or route", text: $model.query)
                .accessibilityIdentifier("query")
                .font(.ah(17))
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !model.query.isEmpty {
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.muted) }
                    .frame(width: 32, height: 44).accessibilityLabel("Clear")
            } else if root {
                // As the home screen (location off) the field is the only header, so it carries Feedback.
                FeedbackButton().padding(.trailing, -10)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .background(wide ? Color.bg : Color.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
    }

    private var resultsList: some View {
        List {
            if let results {
                ForEach(results, id: \.id) { s in
                    Button { focused = false; model.open(s) } label: { ResultRow(stop: s) }
                        .accessibilityIdentifier("result")
                        .listRowSelected(model.selectedStop == s.id && wide)
                }
                if results.isEmpty {
                    Text("No stops match “\(model.query)”").font(.ah(15)).foregroundStyle(Color.muted)
                        .frame(minHeight: 60).listRowSelected(false)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.surface.ignoresSafeArea()) // covers the map beside it too (Duo status pill, landscape)
        .scrollDismissesKeyboard(.immediately)
    }
}

struct ResultRow: View {
    let stop: StopInfo
    var body: some View {
        let (name, dir) = Fmt.splitDirection(stop.name)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if stop.kind != "bus" { Circle().strokeBorder(Color.accent, lineWidth: 3).frame(width: 13, height: 13) }
                    Text(name).font(.ah(17, .semibold, relativeTo: .headline)).lineLimit(1)
                }
                Text(detail(dir)).font(.ah(13, relativeTo: .footnote)).foregroundStyle(Color.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let d = stop.dist {
                Text(Fmt.distance(d)).font(.ah(14, .medium, relativeTo: .subheadline)).monospacedDigit().foregroundStyle(Color.muted)
            }
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }

    private func detail(_ dir: String?) -> String {
        let routes = (stop.routes ?? []).map(Fmt.badge).joined(separator: ", ")
        let head = stop.kind == "bus" ? "Stop \(stop.code ?? stop.id)" : "Station"
        return [head, dir, routes.isEmpty ? nil : routes].compactMap { $0 }.joined(separator: " · ")
    }
}

struct LocationBanner: View {
    @Environment(\.dynamicTypeSize) private var dts
    var body: some View {
        // Accessibility text sizes: the button goes under the text, which a side-by-side row squeezed to a word a line.
        let layout = dts.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            HStack(spacing: 10) {
                Image(systemName: "location.slash").foregroundStyle(Color.muted)
                Text("Turn on location to see what’s near you").font(.ah(14, relativeTo: .subheadline))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, dts.isAccessibilitySize ? 10 : 0)
            if !dts.isAccessibilitySize { Spacer(minLength: 4) }
            Button("Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                .font(.ah(15, .bold)).foregroundStyle(Color.accent).frame(minHeight: 44)
        }
        .padding(.leading, 12).padding(.trailing, 8)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
    }
}

/// Stop pins from `/api/stops`. Only the pins in view are handed to MapKit: stations always, bus stops at
/// every zoom but thinned to one per screen cell, so they spread over the whole view and the map stays fast.
struct StopsMap: View {
    @Environment(AppModel.self) private var model
    @Environment(\.wide) private var wide
    @State private var camera: MapCameraPosition
    @State private var region: MKCoordinateRegion?
    @State private var size = CGSize(width: 390, height: 844)
    @State private var shown: String? // the selected stop the camera went to
    @Namespace private var scope

    /// The first position is fixed when the map is made: one changed on appear loses to `.userLocation` once the
    /// rider's first fix arrives. So a map made anew (a Duo fold, a split view crossing compact/regular width) opens
    /// where the last one was left, and one opening on a stop (by link) doesn't follow the rider away from it.
    init() {
        let m = AppModel.shared
        _camera = State(initialValue: m.mapCamera.map { .camera($0) }
            ?? (m.selectedStop == nil ? .userLocation(fallback: .region(.downtown)) : .region(.downtown)))
    }

    private var visible: [Pin] {
        guard let r = region else { return [] }
        let la = r.span.latitudeDelta * 0.6, lo = r.span.longitudeDelta * 0.6
        // Cells are ~22 pt (bigger on big maps, finer from zoom 13.5 so zoom 15+ keeps nearly every stop), anchored
        // to the map, not the view, so panning doesn't reshuffle pins. Zoom in quarter steps for the same reason.
        // ponytail: worst case ~600 bus pins (13" iPad, zoom 12-13); MKMapView clustering if that gets slow.
        let zoom = (log2(360 * size.width / (256 * r.span.longitudeDelta)) * 4).rounded() / 4
        let cell = max(22, (size.width * size.height).squareRoot() / 24) * min(1, pow(2, 13.5 - zoom)) * 360 / (256 * pow(2, zoom))
        var taken = Set<SIMD2<Int>>()
        return model.pins.filter { p in
            abs(p.lat - r.center.latitude) < la && abs(p.lon - r.center.longitude) < lo
                && (!p.isBus || taken.insert(SIMD2(Int((p.lon / cell).rounded(.down)), Int((p.lat / (cell * 0.65)).rounded(.down)))).inserted)
        }
    }

    var body: some View {
        let selected = model.selectedStop
        let visible = visible
        Map(position: $camera, scope: scope) {
            UserAnnotation()
            ForEach(visible) { p in
                Annotation(p.name, coordinate: p.coordinate) {
                    PinDot(pin: p, selected: p.id == selected)
                        .onTapGesture { model.open(p.id) }
                }
                .annotationTitles(.hidden)
            }
            if let s = selected, let p = model.pins.first(where: { $0.id == s }), !visible.contains(p) {
                Annotation(p.name, coordinate: p.coordinate) { PinDot(pin: p, selected: true) }.annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll, showsTraffic: false))
        .tint(.blue) // the rider's dot stays system blue so it never reads as the selected (accent) stop
        .mapControls {}
        .overlay(alignment: .bottomTrailing) {
            VStack(spacing: 10) {
                MapCompass(scope: scope)
                if !model.locationOff { MapUserLocationButton(scope: scope) }
            }
            .buttonBorderShape(.circle)
            .padding(16)
            .safeAreaPadding(.bottom, 24)
        }
        .mapScope(scope)
        .onMapCameraChange(frequency: .onEnd) { region = $0.region; model.mapCamera = $0.camera; model.mapStop = selected }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .task { await model.loadPins() }
        .onChange(of: selected) { _, id in focus(id) }
        // A stop opened by link before anything knew where it is: go there once it loads.
        .onChange(of: model.stops[selected ?? ""]?.stop.id) { _, _ in if shown != selected { focus(selected) } }
        .onAppear { if selected != model.mapStop || model.mapCamera == nil { focus(selected) } else { shown = selected } }
    }

    private func focus(_ id: String?) {
        guard let id else { return }
        let info = model.stops[id]?.stop ?? model.hints[id] ?? model.nearby?.stops.first { $0.id == id }
        guard let c = model.pins.first(where: { $0.id == id })?.coordinate
                ?? info.map({ CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }) else { return }
        shown = id
        let span = max(region?.span.latitudeDelta ?? 0.01, 0.004)
        withAnimation(.easeOut(duration: 0.2)) {
            camera = .region(.init(center: c, span: .init(latitudeDelta: min(span, 0.012), longitudeDelta: min(span, 0.012))))
        }
    }
}

struct PinDot: View {
    let pin: Pin
    let selected: Bool
    var body: some View {
        ZStack {
            if selected {
                Circle().fill(Color.accent).frame(width: 22, height: 22)
                    .overlay(Circle().stroke(Color.surface, lineWidth: 3))
            } else {
                // Every stop is an accent ring on a surface fill; stations bigger with a thicker ring.
                Circle().fill(Color.surface).frame(width: pin.isBus ? 9 : 16, height: pin.isBus ? 9 : 16)
                    .overlay(Circle().stroke(Color.accent, lineWidth: pin.isBus ? 2 : 4))
            }
        }
        .frame(width: 44, height: 44) // Apple's minimum tap target; the dot itself stays small
        .contentShape(Circle())
        .accessibilityLabel(pin.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("pin")
    }
}

extension MKCoordinateRegion {
    /// Downtown Vancouver, about zoom 13.
    static let downtown = MKCoordinateRegion(center: .init(latitude: 49.2827, longitude: -123.1207),
                                             span: .init(latitudeDelta: 0.045, longitudeDelta: 0.06))
}

// MARK: Feedback (SPEC "Feedback")

/// The Feedback button: in the Nearby header (every width, so the iPad's list column too) and the home search field.
struct FeedbackButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.sendFeedback() } label: {
            Image(systemName: "bubble.left").font(.system(size: 20)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .foregroundStyle(Color.ink)
        .accessibilityLabel("Send feedback")
        .accessibilityIdentifier("feedback")
    }
}

extension AppModel {
    /// The mail app with the feedback email filled in. Where nothing opens `mailto:` (no Mail app), the address and
    /// details go on the clipboard instead, and a toast says so.
    func sendFeedback() {
        let info = Bundle.main.infoDictionary
        let mail = Feedback.mail(
            platform: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone",
            version: info?["CFBundleShortVersionString"] as? String ?? "", build: info?["CFBundleVersion"] as? String ?? "",
            os: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)", device: Self.hardware,
            language: Locale.preferredLanguages.first ?? "")
        guard let url = URL(string: mail.url) else { return }
        UIApplication.shared.open(url) { ok in
            guard !ok else { return }
            UIPasteboard.general.string = mail.text
            self.toast = ToastMessage(text: "No email app found, so the address and details are copied: paste them into an email.")
        }
    }

    /// The model (`iPhone17,1`), never the name the person gave the device.
    private static var hardware: String {
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim }
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

struct Toast: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let toast = model.toast {
            Text(toast.text).font(.ah(15)).foregroundStyle(Color.bg)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Color.ink, in: RoundedRectangle(cornerRadius: 12))
                .padding(16)
                .fixedSize(horizontal: false, vertical: true)
                .onTapGesture { model.toast = nil }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Dismisses the message")
                .task(id: toast.id) {
                    UIAccessibility.post(notification: .announcement, argument: toast.text)
                    try? await Task.sleep(for: .seconds(6))
                    if model.toast == toast { model.toast = nil }
                }
        }
    }
}
