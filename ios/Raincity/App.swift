import SwiftUI

@main
struct RaincityApp: App {
    @State private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            DebugFrame { RootView() }
                .environment(model)
                .onOpenURL { model.openURL($0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { a in a.webpageURL.map(model.openURL) }
        }
    }
}

/// One view tree for every width: the stack keeps its identity (path, scroll) when the window changes
/// between compact and regular width, so rotation, split view and folding an iPhone Duo keep state.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var hsc
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var model = model
        let wide = hsc == .regular
        HStack(spacing: 0) {
            NavigationStack(path: $model.path) {
                HomeView()
                    .navigationDestination(for: Route.self) { r in
                        switch r {
                        case .stop(let id): StopView(id: id)
                        case .search: SearchView()
                        }
                    }
            }
            .frame(width: wide ? 400 : nil)
            if wide {
                Rectangle().fill(Color.line).frame(width: 1).ignoresSafeArea()
                StopsMap().ignoresSafeArea()
            }
        }
        .overlay(alignment: .bottom) { Toast() }
        .environment(\.wide, wide)
        .background(Color.bg)
        .tint(.accent)
        .font(.ah(17))
        .foregroundStyle(Color.ink)
        .onChange(of: phase) { _, p in p == .active ? model.startLocation() : model.stopLocation() }
    }
}

// MARK: Design tokens (SPEC "Design")

extension Color {
    static let bg = Color(light: 0xF7F8FA, dark: 0x0C1016)
    static let surface = Color(light: 0xFFFFFF, dark: 0x151B23)
    static let ink = Color(light: 0x0E1722, dark: 0xE9EEF4)
    static let muted = Color(light: 0x5B6676, dark: 0x98A3B3)
    static let line = Color(light: 0xE3E7ED, dark: 0x232B36)
    static let accent = Color(light: 0x0A7C86, dark: 0x3CC6CF)

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }

    init(hex s: String) {
        self.init(uiColor: UIColor(hex: UInt32(s.dropFirst(), radix: 16) ?? 0))
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Font {
    /// Atkinson Hyperlegible Next (variable, wght 200–800), scaling with Dynamic Type.
    static func ah(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("Atkinson Hyperlegible Next", size: size, relativeTo: style).weight(weight)
    }
}

private struct WideKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var wide: Bool {
        get { self[WideKey.self] }
        set { self[WideKey.self] = newValue }
    }
}

/// Short fades only, and none with Reduce Motion.
struct Fade: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let value: Int
    func body(content: Content) -> some View {
        content.animation(reduce ? nil : .easeOut(duration: 0.2), value: value)
    }
}

/// Debug launch args for simulator checks without Simulator.app:
/// `-frameWidth N` lays the app out in an N pt wide strip
/// with the size class that width would get, like an iPad split view. No-op in Release.
struct DebugFrame<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        #if DEBUG
        let d = UserDefaults.standard
        let w = d.double(forKey: "frameWidth")
        Group {
            if w > 0 {
                HStack(spacing: 0) {
                    content.frame(width: w)
                        .environment(\.horizontalSizeClass, w < 600 ? .compact : .regular)
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                    Color.black.frame(width: 10)
                    Color.gray.opacity(0.35)
                }
                .background(Color.black)
            } else {
                content
            }
        }
        #else
        content
        #endif
    }
}
