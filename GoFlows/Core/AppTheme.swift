import Observation
import SwiftUI
import UIKit

/// Görünüm modu: sistemi izle, her zaman açık ya da her zaman koyu (Android `ThemeMode`).
enum ThemeMode: String, CaseIterable, Identifiable {
    case SYSTEM, LIGHT, DARK

    var id: String { rawValue }

    var label: String {
        switch self {
        case .SYSTEM: return L("tema_modu_sistem")
        case .LIGHT: return L("tema_modu_acik")
        case .DARK: return L("tema_modu_koyu")
        }
    }

    static func fromName(_ name: String?) -> ThemeMode { ThemeMode(rawValue: name ?? "") ?? .SYSTEM }
}

/// Bir temanın tek moddaki bütün renkleri (Android `ThemePalette`). Ekranlar bunlara `GFColor` üzerinden erişir.
/// Gelir hep yeşil, gider hep kırmızıdır; açık modda yalnızca okunurluk için koyulaşır.
struct ThemePalette {
    let isLight: Bool
    let background: Color
    let surface: Color
    let card: Color
    let cardActive: Color
    let divider: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let onAccent: Color
    let income: Color
    let expense: Color
    let warning: Color
    let info: Color
}

private enum Semantic {
    static let darkIncome = Color(hex: "#10B981")
    static let darkExpense = Color(hex: "#EF4444")
    static let darkWarning = Color(hex: "#F59E0B")
    static let darkInfo = Color(hex: "#38BDF8")
    static let lightIncome = Color(hex: "#059669")
    static let lightExpense = Color(hex: "#DC2626")
    static let lightWarning = Color(hex: "#D97706")
    static let lightInfo = Color(hex: "#0284C7")
}

/// Temanın tonuna hafifçe boyanmış koyu nötrler.
private func darkPalette(_ hue: Double, _ sat: Double, _ accent: String, onAccent: Color = .white) -> ThemePalette {
    ThemePalette(
        isLight: false,
        background: Color(hue: hue, saturation: sat, lightness: 0.070),
        surface: Color(hue: hue, saturation: sat, lightness: 0.105),
        card: Color(hue: hue, saturation: sat, lightness: 0.125),
        cardActive: Color(hue: hue, saturation: min(sat * 1.1, 1), lightness: 0.200),
        divider: Color(hue: hue, saturation: sat, lightness: 0.185),
        textPrimary: Color(hue: hue, saturation: min(sat * 0.6, 1), lightness: 0.970),
        textSecondary: Color(hue: hue, saturation: min(sat * 0.8, 1), lightness: 0.650),
        accent: Color(hex: accent), onAccent: onAccent,
        income: Semantic.darkIncome, expense: Semantic.darkExpense, warning: Semantic.darkWarning, info: Semantic.darkInfo
    )
}

/// Açık mod: beyaz kartlar, temanın tonunda çok hafif gri zemin, koyu ve okunaklı yazı.
private func lightPalette(_ hue: Double, _ sat: Double, _ accent: String, onAccent: Color = .white) -> ThemePalette {
    ThemePalette(
        isLight: true,
        background: Color(hue: hue, saturation: sat, lightness: 0.965),
        surface: Color(hue: hue, saturation: sat, lightness: 0.940),
        card: .white,
        cardActive: Color(hue: hue, saturation: min(sat * 1.4, 1), lightness: 0.905),
        divider: Color(hue: hue, saturation: sat, lightness: 0.880),
        textPrimary: Color(hue: hue, saturation: min(sat * 1.2, 1), lightness: 0.110),
        textSecondary: Color(hue: hue, saturation: min(sat * 0.7, 1), lightness: 0.400),
        accent: Color(hex: accent), onAccent: onAccent,
        income: Semantic.lightIncome, expense: Semantic.lightExpense, warning: Semantic.lightWarning, info: Semantic.lightInfo
    )
}

/// Uygulamanın 10 renk teması; her birinin açık ve koyu sürümü vardır (Android `AppTheme`).
enum AppTheme: String, CaseIterable, Identifiable {
    case EMERALD, OCEAN, SAPPHIRE, INDIGO, AMETHYST, ORCHID, AMBER, COPPER, GRAPHITE, MIDNIGHT

    var id: String { rawValue }

    var label: String {
        switch self {
        case .EMERALD: return L("tema_zumrut")
        case .OCEAN: return L("tema_okyanus")
        case .SAPPHIRE: return L("tema_safir")
        case .INDIGO: return L("tema_civit")
        case .AMETHYST: return L("tema_ametist")
        case .ORCHID: return L("tema_orkide")
        case .AMBER: return L("tema_kehribar")
        case .COPPER: return L("tema_bakir")
        case .GRAPHITE: return L("tema_grafit")
        case .MIDNIGHT: return L("tema_gece")
        }
    }

    func palette(dark: Bool) -> ThemePalette { dark ? Self.darkPalettes[self]! : Self.lightPalettes[self]! }

    static func fromName(_ name: String?) -> AppTheme { AppTheme(rawValue: name ?? "") ?? .EMERALD }

    private static let darkPalettes: [AppTheme: ThemePalette] = [
        // Varsayılan; koyu sürümü uygulamanın ilk tasarımıyla birebir aynıdır.
        .EMERALD: ThemePalette(
            isLight: false,
            background: Color(hex: "#0E1216"), surface: Color(hex: "#151B22"), card: Color(hex: "#182028"),
            cardActive: Color(hex: "#253341"), divider: Color(hex: "#24303C"),
            textPrimary: .white, textSecondary: Color(hex: "#94A3B8"),
            accent: Color(hex: "#10B981"), onAccent: .white,
            income: Semantic.darkIncome, expense: Semantic.darkExpense, warning: Semantic.darkWarning, info: Semantic.darkInfo
        ),
        .OCEAN: darkPalette(192, 0.26, "#14B8A6"),
        .SAPPHIRE: darkPalette(220, 0.30, "#3B82F6"),
        .INDIGO: darkPalette(235, 0.26, "#818CF8"),
        .AMETHYST: darkPalette(262, 0.22, "#A78BFA"),
        .ORCHID: darkPalette(322, 0.18, "#EC4899"),
        // Parlak kehribar üstünde beyaz yazı okunmaz; koyu modda vurgu üstü yazı koyudur.
        .AMBER: darkPalette(38, 0.14, "#F5B014", onAccent: Color(hex: "#1C1300")),
        .COPPER: darkPalette(18, 0.14, "#F97316"),
        // Renksiz, sade görünüm: vurgu koyu modda açık gri.
        .GRAPHITE: darkPalette(220, 0.07, "#E2E8F0", onAccent: Color(hex: "#0F172A")),
        // OLED ekranlar için tam siyah.
        .MIDNIGHT: ThemePalette(
            isLight: false,
            background: .black, surface: Color(hex: "#0B0B0C"), card: Color(hex: "#111113"),
            cardActive: Color(hex: "#222226"), divider: Color(hex: "#1E1E22"),
            textPrimary: .white, textSecondary: Color(hex: "#9CA3AF"),
            accent: Color(hex: "#38BDF8"), onAccent: Color(hex: "#00121C"),
            income: Semantic.darkIncome, expense: Semantic.darkExpense, warning: Semantic.darkWarning, info: Color(hex: "#7DD3FC")
        ),
    ]

    private static let lightPalettes: [AppTheme: ThemePalette] = [
        .EMERALD: lightPalette(210, 0.22, "#059669"),
        .OCEAN: lightPalette(192, 0.24, "#0D9488"),
        .SAPPHIRE: lightPalette(220, 0.28, "#2563EB"),
        .INDIGO: lightPalette(235, 0.26, "#4F46E5"),
        .AMETHYST: lightPalette(262, 0.22, "#7C3AED"),
        .ORCHID: lightPalette(322, 0.20, "#DB2777"),
        .AMBER: lightPalette(38, 0.18, "#B45309"),
        .COPPER: lightPalette(18, 0.18, "#C2410C"),
        .GRAPHITE: lightPalette(220, 0.08, "#1E293B"),
        // Saf beyaz, yüksek kontrastlı.
        .MIDNIGHT: ThemePalette(
            isLight: true,
            background: .white, surface: Color(hex: "#F3F4F6"), card: .white,
            cardActive: Color(hex: "#E5E7EB"), divider: Color(hex: "#E5E7EB"),
            textPrimary: Color(hex: "#030712"), textSecondary: Color(hex: "#4B5563"),
            accent: Color(hex: "#0284C7"), onAccent: .white,
            income: Semantic.lightIncome, expense: Semantic.lightExpense, warning: Semantic.lightWarning, info: Color(hex: "#0369A1")
        ),
    ]
}

/// Seçili tema ve mod (Android `ThemeState`). @Observable olduğu için `GFColor` okuyan her görünüm
/// tema değişince kendiliğinden yeniden çizilir. Cihaz genelinde saklanır.
@Observable
final class ThemeState {
    static let shared = ThemeState()

    private static let modeKey = "theme_mode"
    private static let themeKey = "app_theme"

    private(set) var mode: ThemeMode
    private(set) var theme: AppTheme
    /// Sistemin koyu modda olup olmadığı; kök görünüm her değişimde günceller.
    var systemDark = true

    private init() {
        let defaults = UserDefaults.standard
        mode = ThemeMode.fromName(defaults.string(forKey: Self.modeKey))
        theme = AppTheme.fromName(defaults.string(forKey: Self.themeKey))
    }

    /// Seçili moda göre şu an koyu renklerin kullanılıp kullanılmadığı.
    var isDark: Bool {
        switch mode {
        case .SYSTEM: return systemDark
        case .LIGHT: return false
        case .DARK: return true
        }
    }

    var palette: ThemePalette { theme.palette(dark: isDark) }

    /// Kök görünüme verilecek renk şeması; "Sistem" modunda nil (sistemi izler).
    var preferredScheme: ColorScheme? {
        switch mode {
        case .SYSTEM: return nil
        case .LIGHT: return .light
        case .DARK: return .dark
        }
    }

    @MainActor
    func setMode(_ value: ThemeMode) {
        mode = value
        UserDefaults.standard.set(value.rawValue, forKey: Self.modeKey)
        applyToWindows()
    }

    /// Modu pencerelere doğrudan uygular. `preferredColorScheme` açık bir sayfada (Ayarlar) mod değişince o sayfayı
    /// güncellemiyor ve "Sistem"e dönüşte eski zorlamayı bırakmıyor; bu yüzden sistem satır/kart zeminleri
    /// koyu kalıp temanın koyu yazısıyla çakışıyordu. Pencere ayarı açık sayfalara da anında yansır.
    @MainActor
    func applyToWindows() {
        let style: UIUserInterfaceStyle
        switch mode {
        case .SYSTEM: style = .unspecified
        case .LIGHT: style = .light
        case .DARK: style = .dark
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }

    func setTheme(_ value: AppTheme) {
        theme = value
        UserDefaults.standard.set(value.rawValue, forKey: Self.themeKey)
    }
}

extension Color {
    /// HSL renk (Android `Color.hsl`); ton 0...360, doygunluk ve açıklık 0...1.
    init(hue: Double, saturation: Double, lightness: Double) {
        let c = (1 - abs(2 * lightness - 1)) * saturation
        let h = hue.truncatingRemainder(dividingBy: 360) / 60
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let m = lightness - c / 2
        let (r, g, b): (Double, Double, Double)
        switch h {
        case 0..<1: (r, g, b) = (c, x, 0)
        case 1..<2: (r, g, b) = (x, c, 0)
        case 2..<3: (r, g, b) = (0, c, x)
        case 3..<4: (r, g, b) = (0, x, c)
        case 4..<5: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        self.init(.sRGB, red: r + m, green: g + m, blue: b + m, opacity: 1)
    }
}
