import AppKit
import SwiftUI

/// Theme preferences belong to the presentation process, never to the media library.
/// The raw values are stable across launches and independent of the display language.
enum StudioTheme: String, CaseIterable, Identifiable {
    case light, dark
    static let key = "studio.appearance"
    static let initial: StudioTheme = .dark
    var id: String { rawValue }
    var title: String { self == .light ? L("라이트", "Light") : L("다크", "Dark") }
    static func restore(_ defaults: UserDefaults) {
        if defaults.string(forKey: key) == "graphite" { defaults.set(dark.rawValue, forKey: key) }
    }
    var scheme: ColorScheme { self == .light ? .light : .dark }
    var native: NSAppearance? { NSAppearance(named: self == .light ? .aqua : .darkAqua) }
    var background: NSColor {
        switch self {
        case .light: .white
        case .dark: NSColor(srgbRed: 24/255, green: 24/255, blue: 25/255, alpha: 1)
        }
    }
    var canvas: Color { Color(nsColor: background) }
    var ink: Color { scheme == .light ? .black : .white }
    var secondary: Color {
        scheme == .light ? Color(.sRGB, red: 95/255, green: 95/255, blue: 100/255)
                         : Color(.sRGB, red: 161/255, green: 161/255, blue: 166/255)
    }
    var divider: Color {
        switch self {
        case .light: Color(.sRGB, red: 220/255, green: 220/255, blue: 224/255)
        case .dark: Color(.sRGB, red: 57/255, green: 57/255, blue: 60/255)
        }
    }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = StudioTheme.initial
}

extension EnvironmentValues {
    var studioTheme: StudioTheme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

/// Limit AppKit appearance changes to the two management windows. Never change
/// the menu extra, the desktop player or the user's global system appearance.
private struct WindowSurface: NSViewRepresentable {
    let theme: StudioTheme
    final class Anchor: NSView {
        var theme = StudioTheme.initial
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }
        func apply() {
            guard let window else { return }
            if window.appearance?.name != theme.native?.name { window.appearance = theme.native }
            if window.backgroundColor != theme.background { window.backgroundColor = theme.background }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Anchor { Anchor(frame: .zero) }
    func updateNSView(_ view: Anchor, context: Context) {
        view.theme = theme
        view.apply()
    }
}

struct StudioRoot<Content: View>: View {
    @AppStorage(StudioTheme.key) private var theme = StudioTheme.initial
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.canvas.ignoresSafeArea())
            .background(WindowSurface(theme: theme).frame(width: 0, height: 0))
            .environment(\.studioTheme, theme)
            .environment(\.locale, AppLanguage.current.locale)
            .preferredColorScheme(theme.scheme)
            .tint(Color(nsColor: .systemBlue))
    }
}

extension View {
    /// Use Apple's native interactive materials only for the control layer.
    @ViewBuilder func studioAction(primary: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if primary { self.buttonStyle(.glassProminent) }
            else { self.buttonStyle(.glass) }
        } else {
            if primary { self.buttonStyle(.borderedProminent) }
            else { self.buttonStyle(.bordered) }
        }
    }

    @ViewBuilder func studioTransport() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: .rect(cornerRadius: 26))
        } else {
            self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}
