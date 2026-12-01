import AppKit
import Observation
import SwiftUI

/// The user's tab bar look (Settings → Tab Bar): size, tab width, accent colour and tint.
/// Saved in UserDefaults. Bars read it live; the app re-fits groups when the bar height changes.
@MainActor
@Observable
public final class TabBarAppearance {
    public enum Size: String, CaseIterable, Identifiable, Sendable {
        case small, medium, large
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
    }

    public enum TabWidth: String, CaseIterable, Identifiable, Sendable {
        case narrow, normal, wide
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
    }

    /// Preset accents, plus `.custom` (see `customColor`).
    public enum Accent: String, CaseIterable, Identifiable, Sendable {
        case system, orange, blue, purple, pink, green, graphite, custom
        public var id: String { rawValue }
        public var title: String { self == .system ? "System" : rawValue.capitalized }
    }

    public static let shared = TabBarAppearance(defaults: .standard)
    /// TandemTabs brand orange (#FF6B00).
    public static let brandOrange = Color(.sRGB, red: 1.0, green: 0.42, blue: 0.0)

    enum Key {
        static let size = "TTTabBarSize"
        static let tabWidth = "TTTabBarTabWidth"
        static let accent = "TTTabBarAccent"
        static let customColor = "TTTabBarCustomColor"
        static let tinted = "TTTabBarTinted"
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Called after any change, with whether the bar height changed (the app re-fits groups).
    @ObservationIgnored public var onChange: @MainActor (_ barHeightChanged: Bool) -> Void = { _ in }

    public var size: Size { didSet { save(size.rawValue, Key.size, heightChanged: size != oldValue) } }
    public var tabWidth: TabWidth { didSet { save(tabWidth.rawValue, Key.tabWidth) } }
    public var accent: Accent { didSet { save(accent.rawValue, Key.accent) } }
    /// sRGB components of the custom accent.
    public var customColor: RGB { didSet { save(customColor.hex, Key.customColor) } }
    public var tinted: Bool { didSet { save(tinted, Key.tinted) } }

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        size = defaults.string(forKey: Key.size).flatMap(Size.init(rawValue:)) ?? .medium
        tabWidth = defaults.string(forKey: Key.tabWidth).flatMap(TabWidth.init(rawValue:)) ?? .normal
        accent = defaults.string(forKey: Key.accent).flatMap(Accent.init(rawValue:)) ?? .system
        customColor = defaults.string(forKey: Key.customColor).flatMap(RGB.init(hex:)) ?? RGB(red: 1, green: 0.42, blue: 0)
        tinted = defaults.bool(forKey: Key.tinted)
    }

    private func save(_ value: Any, _ key: String, heightChanged: Bool = false) {
        defaults.set(value, forKey: key)
        onChange(heightChanged)
    }

    // MARK: Derived metrics

    public var barHeight: CGFloat {
        switch size {
        case .small: 28
        case .medium: TabBarGeometry.barHeight
        case .large: 40
        }
    }

    public var titleFontSize: CGFloat {
        switch size {
        case .small: 11
        case .medium: 12
        case .large: 13
        }
    }

    public var iconSize: CGFloat {
        switch size {
        case .small: 14
        case .medium: 16
        case .large: 18
        }
    }

    public var minTabWidth: CGFloat {
        switch tabWidth {
        case .narrow: 80
        case .normal: TabStripLayout.defaultMinTabWidth
        case .wide: 140
        }
    }

    public var maxTabWidth: CGFloat {
        switch tabWidth {
        case .narrow: 150
        case .normal: TabStripLayout.defaultMaxTabWidth
        case .wide: 320
        }
    }

    public func color(for accent: Accent) -> Color {
        switch accent {
        case .system: .accentColor
        case .orange: Self.brandOrange
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .green: .green
        case .graphite: Color(nsColor: .systemGray)
        case .custom: customColor.color
        }
    }

    public var accentColor: Color { color(for: accent) }

    /// sRGB colour that round-trips through UserDefaults as "#RRGGBB".
    public struct RGB: Equatable, Sendable {
        public var red: Double
        public var green: Double
        public var blue: Double

        public init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        public init?(hex: String) {
            let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
            guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
            red = Double((value >> 16) & 0xFF) / 255
            green = Double((value >> 8) & 0xFF) / 255
            blue = Double(value & 0xFF) / 255
        }

        public init(_ color: Color) {
            let ns = NSColor(color).usingColorSpace(.sRGB) ?? .orange
            self.init(red: Double(ns.redComponent), green: Double(ns.greenComponent), blue: Double(ns.blueComponent))
        }

        public var hex: String {
            func byte(_ v: Double) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
            return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
        }

        public var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
    }
}
