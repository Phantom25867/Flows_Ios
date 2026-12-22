import SwiftUI

extension View {
    /// Ana para birimi ve ülke değişikliği pencereleri (Android `MainCurrencyChangeDialog` ve
    /// `CountryCurrencySuggestionDialog`). Üst üste açılan sayfalarda yalnızca en üstteki ekran [isActive] verir.
    func mainCurrencyDialogs(store: FinanceStore, isActive: Bool = true) -> some View {
        modifier(MainCurrencyDialogs(store: store, isActive: isActive))
    }
}

private struct MainCurrencyDialogs: ViewModifier {
    let store: FinanceStore
    let isActive: Bool

    func body(content: Content) -> some View {
        content.overlay {
            if isActive {
                if let target = store.pendingCurrencyChange {
                    DialogContainer(onDismiss: { store.pendingCurrencyChange = nil }) {
                        MainCurrencyChangeDialog(store: store, target: target)
                    }
                } else if let country = store.pendingCountrySuggestion {
                    DialogContainer(onDismiss: { store.pendingCountrySuggestion = nil }) {
                        CountryCurrencySuggestion(store: store, country: country)
                    }
                }
            }
        }
    }
}

/// Karartılmış zemin üzerinde ortalanmış kart; dışına dokununca kapanır.
private struct DialogContainer<Content: View>: View {
    let onDismiss: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
                .accessibilityHidden(true)
            content
                .padding(22)
                .frame(maxWidth: 420, alignment: .leading)
                .background(GFColor.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .padding(.horizontal, 24)
                .accessibilityAddTraits(.isModal)
        }
    }
}

/// İki yol sunar: kayıtlar kendi birimlerinde kalır ve kurla çevrilerek gösterilir (önerilen) ya da
/// tüm kayıtlar bugünkü kurla kalıcı olarak yeni birime dönüştürülür.
private struct MainCurrencyChangeDialog: View {
    let store: FinanceStore
    let target: AppCurrency
    @State private var convertRecords = false

    var body: some View {
        let from = store.mainCurrency
        let rates = store.rates.rates
        let refreshing = store.rates.isRefreshing
        let rate = rates?.convert(1, from: target.code, to: from.code)
        VStack(alignment: .leading, spacing: 14) {
            Text(L("ana_para_birimi_2", from.symbol, target.symbol))
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(GFColor.textPrimary)
            if let rate {
                Text(L("guncel_kur_1", target.symbol, Self.formatRate(rate), from.symbol))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(GFColor.textPrimary)
                option(selected: !convertRecords, title: L("kayitlari_oldugu_gibi_koru"),
                       description: L("eski_islemlerin_olarak_kalir", from.symbol, target.symbol, target.symbol)) {
                    convertRecords = false
                }
                option(selected: convertRecords, title: L("tum_kayitlari_ya_cevir", target.symbol),
                       description: L("butun_islemler_bugunku_kurla", target.symbol)) {
                    convertRecords = true
                }
                Text(L("kategori_limitlerin_ve_birikim", target.symbol))
                    .font(.system(size: 12))
                    .foregroundStyle(GFColor.textSecondary)
            } else {
                Text(L(refreshing ? "guncel_doviz_kurlari_aliniyor" : "mevcut_tutarlari_cevirmek_icin"))
                    .font(.system(size: 14))
                    .foregroundStyle(GFColor.textSecondary)
                if refreshing {
                    ProgressView().progressViewStyle(.linear).tint(GFColor.accent)
                }
            }
            HStack(spacing: 20) {
                Spacer()
                Button(L("vazgec")) { store.pendingCurrencyChange = nil }
                    .foregroundStyle(GFColor.textSecondary)
                if rate != nil {
                    Button(L("uygula")) { store.applyMainCurrency(target, convertRecords: convertRecords) }
                        .fontWeight(.bold)
                        .foregroundStyle(GFColor.accent)
                } else {
                    Button(L("tekrar_dene")) { Task { await store.refreshRates(force: true) } }
                        .fontWeight(.bold)
                        .foregroundStyle(refreshing ? GFColor.textSecondary : GFColor.accent)
                        .disabled(refreshing)
                }
            }
            .buttonStyle(.borderless)
            .padding(.top, 4)
        }
    }

    private func option(selected: Bool, title: String, description: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? GFColor.accent : GFColor.textSecondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(GFColor.textPrimary)
                    Text(description).font(.system(size: 12)).foregroundStyle(GFColor.textSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? GFColor.accent : GFColor.divider))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    static func formatRate(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = MoneyPreferences.locale
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 4
        formatter.roundingMode = .halfUp
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

/// Ülke değişince: o ülkenin yaygın para birimine geçme önerisi.
private struct CountryCurrencySuggestion: View {
    let store: FinanceStore
    let country: AppCountry

    var body: some View {
        let locale = L10n.locale
        let current = store.mainCurrency
        let suggested = country.defaultCurrency
        let countryName = country.displayName(locale: locale)
        VStack(alignment: .leading, spacing: 14) {
            Text(L("para_birimi_de_degissin"))
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(GFColor.textPrimary)
            Text(message(countryName: countryName, suggested: suggested, current: current, locale: locale))
                .font(.system(size: 14))
                .foregroundStyle(GFColor.textSecondary)
            HStack(spacing: 20) {
                Spacer()
                Button(L("ile_devam_et", current.symbol)) { store.pendingCountrySuggestion = nil }
                    .foregroundStyle(GFColor.textSecondary)
                Button(L("kullan", suggested.symbol)) {
                    store.pendingCountrySuggestion = nil
                    store.requestMainCurrency(suggested)
                }
                .fontWeight(.bold)
                .foregroundStyle(GFColor.accent)
            }
            .buttonStyle(.borderless)
        }
    }

    private func message(countryName: String, suggested: AppCurrency, current: AppCurrency, locale: Locale) -> String {
        let parts: [String] = [
            L("icin_yaygin_para_birimi", countryName, suggested.displayName(locale: locale), suggested.symbol),
            L("ana_para_birimini_yapmak", suggested.symbol),
            L("istersen_ile_devam_edebilirsin", current.displayName(locale: locale), countryName)
        ]
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
    }
}
