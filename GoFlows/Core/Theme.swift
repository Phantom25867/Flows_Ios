import SwiftUI

/// Uygulama renkleri (Android `GoFlowsColors`): seçili tema ve moda göre `ThemeState`'ten okunur.
/// `green`/`red`/`orange`/`blue` anlamlı renklerdir (gelir, gider, uyarı, bilgi); düğme ve seçimler `accent` kullanır.
enum GFColor {
    private static var p: ThemePalette { ThemeState.shared.palette }

    static var isLight: Bool { p.isLight }
    static var background: Color { p.background }
    static var surface: Color { p.surface }
    /// Pencerenin açık/koyu durumuna göre UIKit'in kendisinin çözdüğü zemin rengi. Gezinme çubuğu gibi
    /// UIKit'in önbelleğe aldığı yerlerde mod değişince de doğru renge geçer.
    static var surfaceAdaptive: Color {
        let theme = ThemeState.shared.theme
        return Color(uiColor: UIColor { traits in
            UIColor(theme.palette(dark: traits.userInterfaceStyle == .dark).surface)
        })
    }
    static var card: Color { p.card }
    static var cardActive: Color { p.cardActive }
    static var divider: Color { p.divider }
    static var textPrimary: Color { p.textPrimary }
    static var textSecondary: Color { p.textSecondary }
    /// İkincil yazıdan biraz daha belirgin metin (iOS'a özgü ara ton).
    static var textMuted: Color { p.textPrimary.opacity(p.isLight ? 0.78 : 0.82) }
    static var accent: Color { p.accent }
    static var onAccent: Color { p.onAccent }
    static var green: Color { p.income }
    static var red: Color { p.expense }
    static var orange: Color { p.warning }
    static var blue: Color { p.info }
    /// Altın / yatırım vurgusu; açık zeminde okunurluk için koyulaşır.
    static var gold: Color { p.isLight ? Color(hex: "#B7791F") : Color(hex: "#F5C542") }

    /// Tutar rengi: gelir yeşil, gider kırmızı, transfer (gelir/gider değil) mavi.
    static func amount(_ type: TransactionType) -> Color {
        switch type {
        case .INCOME: return green
        case .EXPENSE: return red
        case .TRANSFER: return blue
        }
    }

    static let subCategoryPalette: [Color] = [
        "#10B981", "#38BDF8", "#F59E0B", "#A78BFA", "#FB7185",
        "#2DD4BF", "#F472B6", "#818CF8", "#FB923C", "#A3E635"
    ].map { Color(hex: $0) }

    static func subCategoryAccent(_ sortOrder: Int) -> Color {
        let count = subCategoryPalette.count
        return subCategoryPalette[((sortOrder % count) + count) % count]
    }
}

extension Color {
    /// "#RRGGBB" veya "#AARRGGBB" metninden renk.
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&value)
        let hasAlpha = hex.count > 7
        let a = hasAlpha ? Double((value >> 24) & 0xFF) / 255 : 1
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

extension TransactionCategory {
    var color: Color { Color(hex: colorHex) }
    var symbol: String { MaterialSymbol.sf(iconName) }
}

/// Uygulamadaki kart görünümü.
struct GFCard<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GFColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(GFColor.divider))
    }
}

/// Kategori ikonu: renkli yuvarlak zemin üzerinde SF Symbol.
struct CategoryIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 38

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.16), in: Circle())
    }
}
