import SwiftUI

/// Uygulama renkleri (Android `GoFlowsColors`). Tasarım koyu tema üzerine kuruludur.
enum GFColor {
    static let background = Color(hex: "#0E1216")
    static let surface = Color(hex: "#151B22")
    static let card = Color(hex: "#182028")
    static let cardActive = Color(hex: "#253341")
    static let green = Color(hex: "#10B981")
    static let red = Color(hex: "#EF4444")
    static let orange = Color(hex: "#F59E0B")
    static let blue = Color(hex: "#38BDF8")
    static let gold = Color(hex: "#F5C542")
    static let textSecondary = Color(hex: "#94A3B8")
    static let textMuted = Color(hex: "#CBD5E1")
    static let divider = Color(hex: "#24303C")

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

/// Android'deki Material ikon adlarını SF Symbols karşılıklarına çevirir.
enum MaterialSymbol {
    private static let map: [String: String] = [
        "restaurant": "fork.knife", "home": "house.fill", "directions_car": "car.fill",
        "shopping_bag": "bag.fill", "subscriptions": "play.rectangle.on.rectangle.fill",
        "health_and_safety": "cross.case.fill", "celebration": "party.popper.fill",
        "account_balance": "building.columns.fill", "family_restroom": "figure.2.and.child.holdinghands",
        "account_balance_wallet": "wallet.pass.fill", "work": "briefcase.fill", "trending_up": "chart.line.uptrend.xyaxis",
        "key": "key.fill", "devices": "laptopcomputer.and.iphone", "volunteer_activism": "hands.sparkles.fill",
        "add": "plus", "more_horiz": "ellipsis", "swap_horiz": "arrow.left.arrow.right",
        "shopping_cart": "cart.fill", "coffee": "cup.and.saucer.fill", "delivery_dining": "bicycle",
        "nightlife": "wineglass.fill", "apartment": "building.2.fill", "bolt": "bolt.fill",
        "local_fire_department": "flame.fill", "water_drop": "drop.fill", "wifi": "wifi",
        "smartphone": "iphone", "chair": "chair.lounge.fill", "local_gas_station": "fuelpump.fill",
        "directions_bus": "bus.fill", "local_taxi": "car.side.fill", "local_parking": "parkingsign",
        "build": "wrench.and.screwdriver.fill", "verified_user": "checkmark.shield.fill", "car_rental": "key.horizontal.fill",
        "checkroom": "tshirt.fill", "face": "face.smiling", "content_cut": "scissors",
        "live_tv": "tv.fill", "cloud": "cloud.fill", "card_membership": "person.text.rectangle.fill",
        "medication": "pills.fill", "medical_services": "stethoscope", "fitness_center": "dumbbell.fill",
        "visibility": "eyeglasses", "flight": "airplane", "confirmation_number": "ticket.fill",
        "sports_esports": "gamecontroller.fill", "menu_book": "book.fill", "request_quote": "doc.text.fill",
        "payments": "banknote.fill", "security": "lock.shield.fill", "savings": "dollarsign.circle.fill",
        "school": "graduationcap.fill", "child_care": "figure.and.child.holdinghands", "pets": "pawprint.fill",
        "card_giftcard": "gift.fill", "redeem": "giftcard.fill", "schedule": "clock.fill",
        "laptop": "laptopcomputer", "storefront": "storefront.fill", "receipt_long": "doc.plaintext.fill",
        "paid": "dollarsign.circle", "percent": "percent", "candlestick_chart": "chart.bar.xaxis",
        "business": "building.fill", "apps": "square.grid.2x2.fill", "copyright": "c.circle.fill",
        "currency_exchange": "arrow.triangle.2.circlepath", "attach_money": "dollarsign",
        "cleaning_services": "bubbles.and.sparkles.fill", "diversity_3": "person.3.fill",
        "inventory_2": "archivebox.fill", "elderly": "figure.walk"
    ]

    /// Özel kategori için seçilebilen simgeler (Material adlarıyla saklanır ki Android'de de çözülsün).
    static var options: [String] {
        let skip: Set<String> = ["add", "swap_horiz"]
        var seen = Set<String>()
        return map.keys.sorted().filter { !skip.contains($0) && seen.insert(map[$0]!).inserted }
    }

    static func sf(_ materialName: String) -> String {
        map[materialName] ?? "circle.fill"
    }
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
