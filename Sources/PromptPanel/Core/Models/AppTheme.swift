import AppKit
import SwiftUI

/// User-facing appearance preference.
///
/// `.system` defers to the current macOS appearance; `.light` / `.dark`
/// override it. The selection is persisted under
/// `Constants.SettingsKey.appTheme`.
enum AppTheme: String, CaseIterable, Identifiable, Codable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light:  return "浅色"
        case .dark:   return "深色"
        }
    }

    var systemImageName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light:  return "sun.max"
        case .dark:   return "moon"
        }
    }

    /// Maps to SwiftUI's `.preferredColorScheme`; `nil` means follow system.
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }

    /// Maps to AppKit `NSAppearance` for NSWindow/NSPanel chrome; `nil` follows system.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light:  return NSAppearance(named: .aqua)
        case .dark:   return NSAppearance(named: .darkAqua)
        }
    }

    static func resolve(_ rawValue: String?) -> AppTheme {
        guard let rawValue, let theme = AppTheme(rawValue: rawValue) else {
            return .system
        }
        return theme
    }
}

/// The palette is local to the device. The sidebar stays dark even in a light window.
enum AppPalette: String, CaseIterable, Identifiable, Sendable {
    case mono, blue, pine, amber

    var id: Self { self }

    var title: String {
        switch self {
        case .mono: return "黑白"
        case .blue: return "海蓝"
        case .pine: return "松绿"
        case .amber: return "琥珀"
        }
    }

    private struct Swatch {
        let accent: Color
        let sidebar: Color

        init(light: UInt32, dark: UInt32) {
            accent = Constants.VisualStyle.dynamicColor(dark: dark, light: light)
            sidebar = Color(nsColor: Constants.VisualStyle.nsColor(hex: dark))
        }
    }

    // Share the dynamic colors between rows instead of allocating providers while scrolling.
    private static let graphite = Swatch(light: 0x151617, dark: 0xf4f4f4)
    private static let ocean = Swatch(light: 0x164e90, dark: 0xa4cfff)
    private static let forest = Swatch(light: 0x085643, dark: 0x89e0bc)
    private static let ochre = Swatch(light: 0x844409, dark: 0xffca86)

    private var swatch: Swatch {
        switch self {
        case .mono: return Self.graphite
        case .blue: return Self.ocean
        case .pine: return Self.forest
        case .amber: return Self.ochre
        }
    }

    var accent: Color { swatch.accent }
    var sidebarSelected: Color { swatch.sidebar }
    var accentDim: Color { accent.opacity(self == .mono ? 0.10 : 0.13) }
    var accentHover: Color { accent.opacity(0.18) }
    var accentBorder: Color { accent.opacity(0.56) }
}

private struct AppPaletteKey: EnvironmentKey {
    static let defaultValue = AppPalette.mono
}

extension EnvironmentValues {
    var appPalette: AppPalette {
        get { self[AppPaletteKey.self] }
        set { self[AppPaletteKey.self] = newValue }
    }
}
