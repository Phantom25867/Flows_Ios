import SwiftUI

// Ayarlar pencereleri (Android `SettingsScreen.kt`'deki `AlertDialog`'lar): uygulama dili, ana para birimi, ülke,
// yaklaşan ödemeler (`SingleChoiceDialog`), bütçe dönemi başlangıcı (`BudgetCategoryDialog`) ve günlük hatırlatıcı
// saati (`ReminderTimeDialog`). Hepsi karartılmış zemin üzerinde ortalanmış karttır; dışına dokununca kapanır.

/// Ayarlar'da açık olan pencere.
enum SettingsDialogKind: String, Identifiable {
    case language, currency, country, horizon, budgetStart, reminderTime

    var id: String { rawValue }
}

/// Ortalanmış pencere çerçevesi: başlık, içerik ve sağ altta düğmeler.
struct SettingsDialogFrame<Content: View, Buttons: View>: View {
    let title: String
    let onDismiss: () -> Void
    let content: Content
    let buttons: Buttons

    init(
        title: String,
        onDismiss: @escaping () -> Void,
        @ViewBuilder content: () -> Content,
        @ViewBuilder buttons: () -> Buttons
    ) {
        self.title = title
        self.onDismiss = onDismiss
        self.content = content()
        self.buttons = buttons()
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(GFColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                content
                HStack(spacing: 20) {
                    Spacer(minLength: 0)
                    buttons
                }
                .buttonStyle(.borderless)
            }
            .padding(22)
            .frame(maxWidth: 420, alignment: .leading)
            .background(GFColor.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .padding(.horizontal, 24)
            .padding(.vertical, 40)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, onDismiss)
        }
    }
}

/// Liste penceresindeki seçenek satırı. `boxed` Android `SingleChoiceDialog` görünümüdür (zeminli, açıklamalı).
struct SettingsChoiceRow: View {
    let title: String
    var subtitle: String? = nil
    let selected: Bool
    var boxed: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: boxed ? .semibold : .regular))
                        .foregroundStyle(GFColor.textPrimary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(GFColor.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(GFColor.accent)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, boxed ? 14 : 12)
            .padding(.vertical, boxed ? 12 : 10)
            .background {
                if boxed {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(selected ? GFColor.cardActive : GFColor.surface)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Uzun seçenek listesi (dil, para birimi, ülke): kaydırılabilir, en çok [maxHeight] yükseklikte.
private struct SettingsChoiceList<Content: View>: View {
    var maxHeight: CGFloat = 420
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) { content }
        }
        .frame(maxHeight: maxHeight)
    }
}

/// Ayarlar pencerelerinin içerikleri.
struct SettingsDialogContent: View {
    let kind: SettingsDialogKind
    let store: FinanceStore
    let onClose: () -> Void
    /// Bütçe dönemi penceresindeki "Kategori limitlerini düzenle" (verilmezse gösterilmez).
    var onManageLimits: (() -> Void)? = nil

    var body: some View {
        switch kind {
        case .language: languageDialog
        case .currency: currencyDialog
        case .country: countryDialog
        case .horizon: horizonDialog
        case .budgetStart: SettingsBudgetStartDialog(store: store, onClose: onClose, onManageLimits: onManageLimits)
        case .reminderTime: reminderTimeDialog
        }
    }

    private var closeButton: some View {
        Button(L("kapat"), action: onClose).foregroundStyle(GFColor.textSecondary)
    }

    /// Uygulama dili (Android `showLanguageDialog`): "Cihaz dili (…)" ve 10 dil; seçim hemen uygulanır.
    private var languageDialog: some View {
        let current = LanguageState.shared.selected ?? ""
        return SettingsDialogFrame(title: L("uygulama_dili_secin"), onDismiss: onClose) {
            SettingsChoiceList {
                ForEach([""] + LanguageState.supported, id: \.self) { code in
                    SettingsChoiceRow(title: Self.languageLabel(code), selected: code == current) {
                        onClose()
                        if code != current { LanguageState.shared.select(code) }
                    }
                }
            }
        } buttons: {
            closeButton
        }
    }

    /// Dil listesindeki ad; "" cihaz dilidir ve o anki cihaz dilini de belirtir.
    static func languageLabel(_ code: String) -> String {
        code.isEmpty ? L("cihaz_dili", LanguageState.deviceLanguageName) : LanguageState.nativeName(code)
    }

    /// Ana para birimi (Android `showCurrencyDialog`): ilk açılışta seçilen en üstte, kalanı kullanım sırasıyla.
    /// Seçim `requestMainCurrency` ile sorulur (kayıtlar korunsun mu / çevrilsin mi penceresi).
    private var currencyDialog: some View {
        let current = store.mainCurrency
        return SettingsDialogFrame(title: L("para_birimi_secin"), onDismiss: onClose) {
            SettingsChoiceList {
                ForEach(AppCurrency.pickerOrder(pinned: store.regionSetupCurrency)) { currency in
                    SettingsChoiceRow(title: Self.currencyLabel(currency), selected: currency == current) {
                        onClose()
                        store.requestMainCurrency(currency)
                    }
                }
            }
        } buttons: {
            closeButton
        }
    }

    static func currencyLabel(_ currency: AppCurrency) -> String {
        "\(currency.symbol)  \(currency.displayName(locale: L10n.locale)) (\(currency.code))"
    }

    /// Ülke (Android `showCountryDialog`): ilk açılışta seçilen en üstte, kalanı alfabetik. Ülke değişince
    /// para birimi önerilir (`chooseCountry`).
    private var countryDialog: some View {
        let current = store.country
        return SettingsDialogFrame(title: L("ulke_secin"), onDismiss: onClose) {
            SettingsChoiceList {
                ForEach(AppCountry.sorted(for: L10n.locale).pinnedFirst(store.regionSetupCountry)) { country in
                    SettingsChoiceRow(title: country.displayName(locale: L10n.locale), selected: country == current) {
                        onClose()
                        store.chooseCountry(country)
                    }
                }
            }
        } buttons: {
            closeButton
        }
    }

    /// Yaklaşan ödemeler (Android `SingleChoiceDialog`): açıklamalı üç seçenek.
    private var horizonDialog: some View {
        let selected = SettingsChoices.horizonIndex(store.settings.storyHorizonDays)
        let descriptions = [L("en_yakin_3_gunu"), L("en_yakin_7_gunu"), L("tum_yaklasan_odemeleri_goster")]
        return SettingsDialogFrame(title: L("yaklasan_odemeler"), onDismiss: onClose) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(SettingsChoices.horizonOptions.enumerated()), id: \.offset) { index, days in
                    SettingsChoiceRow(title: Self.horizonLabel(days), subtitle: descriptions[index],
                                      selected: index == selected, boxed: true) {
                        store.settings.storyHorizonDays = days
                        onClose()
                    }
                }
            }
        } buttons: {
            closeButton
        }
    }

    /// Yaklaşan ödemeler değerinin kısa adı (Android `horizonLabel`).
    static func horizonLabel(_ days: Int) -> String {
        switch days {
        case 3: return L("n_3_gun")
        case 7: return L("n_7_gun")
        case 30: return L("tum_ay")
        default: return LP("gun_2", days, days)
        }
    }

    /// Günlük hatırlatıcı saati (Android `ReminderTimeDialog`): 15 dakikalık adımlar, seçili saat vurgulu.
    private var reminderTimeDialog: some View {
        let current = store.settings.dailyReminderMinutes
        return SettingsDialogFrame(title: L("gonderim_saati"), onDismiss: onClose) {
            SettingsChoiceList(maxHeight: 360) {
                ForEach(DailyReminderSchedule.options, id: \.self) { minutes in
                    let selected = minutes == current
                    Button {
                        store.settings.dailyReminderMinutes = minutes
                        onClose()
                    } label: {
                        Text(verbatim: DailyReminderSchedule.format(minutes))
                            .font(.system(size: 16, weight: selected ? .bold : .regular))
                            .foregroundStyle(selected ? GFColor.accent : GFColor.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        } buttons: {
            Button(L("vazgec"), action: onClose).foregroundStyle(GFColor.textSecondary)
        }
    }
}

/// Bütçe dönemi başlangıcı (Android `BudgetCategoryDialog`): "Her ayın N. günü…" ve 1–28 kaydırıcı, altında
/// "Kategori limitlerini düzenle". Gün sürüklerken yalnızca gösterilir; bırakınca ya da pencere kapanınca bir kez yazılır.
private struct SettingsBudgetStartDialog: View {
    let store: FinanceStore
    let onClose: () -> Void
    let onManageLimits: (() -> Void)?
    @State private var dayDraft: Double

    init(store: FinanceStore, onClose: @escaping () -> Void, onManageLimits: (() -> Void)?) {
        self.store = store
        self.onClose = onClose
        self.onManageLimits = onManageLimits
        _dayDraft = State(initialValue: Double(SettingsChoices.budgetStartDay(Double(store.settings.budgetStartDay))))
    }

    var body: some View {
        SettingsDialogFrame(title: L("butce_donem_baslangici"), onDismiss: close) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("her_ayin_gunu_yeni", SettingsChoices.budgetStartDay(dayDraft)))
                    .font(.system(size: 13))
                    .foregroundStyle(GFColor.textSecondary)
                Slider(value: $dayDraft, in: 1...28, step: 1, onEditingChanged: { editing in
                    if !editing { commit() }
                })
                .tint(GFColor.accent)
                .accessibilityLabel(L("butce_donem_baslangici"))
                .accessibilityValue(L("gun", SettingsChoices.budgetStartDay(dayDraft)))
                if let onManageLimits {
                    Button {
                        commit()
                        onManageLimits()
                    } label: {
                        Text(L("kategori_limitlerini_duzenle"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(GFColor.accent)
                    }
                    .buttonStyle(.borderless)
                }
            }
        } buttons: {
            Button(L("tamam"), action: close)
                .fontWeight(.bold)
                .foregroundStyle(GFColor.accent)
        }
    }

    private func commit() {
        let day = SettingsChoices.budgetStartDay(dayDraft)
        if store.settings.budgetStartDay != day { store.settings.budgetStartDay = day }
    }

    private func close() {
        commit()
        onClose()
    }
}
