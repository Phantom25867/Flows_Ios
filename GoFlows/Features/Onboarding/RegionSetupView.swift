import StoreKit
import SwiftUI

/// İlk açılış kurulumu (Android `RegionSetupDialog`): tek ekran. Üstte ülke, altında uygulama dili, en altta para
/// birimi. Uygulamanın indirildiği App Store ülkesi seçili ve listenin başında gelir; desteklenmiyorsa cihaz bölgesi.
/// Para birimi ülkenin para birimine göre önerilir (ülke değişince o da değişir). Her satıra dokununca altında liste
/// açılır. "Devam et" ile tek seferde kaydedilir; dil de Android'deki gibi bu düğmeye basılınca uygulanır.
struct RegionSetupView: View {
    let store: FinanceStore

    /// Aynı anda açık olabilen tek liste.
    private enum SetupSection { case country, language, currency }

    @State private var guessed: AppCountry = AppCountry.deviceDefault()
    @State private var country: AppCountry = AppCountry.deviceDefault()
    @State private var currency: AppCurrency = AppCountry.deviceDefault().defaultCurrency
    /// Seçilen dil kodu; boş metin cihaz dili.
    @State private var language: String = LanguageState.shared.selected ?? ""
    @State private var expanded: SetupSection?
    @State private var touched = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("region_setup_title"))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(GFColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(L("region_setup_hint"))
                    .font(.system(size: 13))
                    .foregroundStyle(GFColor.textSecondary)
                    .padding(.bottom, 8)

                field(L("ulke"), value: country.displayName(locale: L10n.locale), section: .country) {
                    ForEach(AppCountry.sorted(for: L10n.locale).pinnedFirst(guessed)) { option in
                        row(option.displayName(locale: L10n.locale), selected: option == country) {
                            country = option
                            // Ülke değişince önerilen para birimi de o ülkeninki olur.
                            currency = option.defaultCurrency
                            touched = true
                            expanded = nil
                        }
                    }
                }

                field(L("uygulama_dili"), value: languageName(language), section: .language) {
                    ForEach([""] + LanguageState.supported, id: \.self) { code in
                        row(languageName(code), selected: code == language) {
                            language = code
                            expanded = nil
                        }
                    }
                }

                field(L("acc_currency"), value: currencyLabel(currency), section: .currency) {
                    ForEach(AppCurrency.pickerOrder(pinned: country.defaultCurrency)) { option in
                        row(currencyLabel(option), selected: option == currency) {
                            currency = option
                            touched = true
                            expanded = nil
                        }
                    }
                }

                Button(action: finish) {
                    Text(L("devam_et"))
                        .font(.system(size: 15, weight: .bold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(GFColor.accent, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(GFColor.onAccent)
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(GFColor.background.ignoresSafeArea())
        .interactiveDismissDisabled()
        .task {
            // App Store vitrini (uygulamanın indirildiği ülke); alınamazsa cihaz bölgesi kalır.
            let storefront = await Storefront.current?.countryCode
            let guess = AppCountry.firstLaunchGuess(storefront: storefront, regionCode: Locale.current.region?.identifier)
            guessed = guess
            if !touched {
                country = guess
                currency = guess.defaultCurrency
            }
        }
    }

    private func finish() {
        store.completeRegionSetup(country: country, currency: currency)
        // Dil, kayıtlardan sonra ve yalnızca değiştiyse uygulanır (Android ile aynı; cihaz dilinde kalan
        // kullanıcının sistem dil ayarına dokunulmaz).
        if language != (LanguageState.shared.selected ?? "") {
            LanguageState.shared.select(language)
        }
    }

    private func languageName(_ code: String) -> String {
        code.isEmpty ? L("cihaz_dili", LanguageState.deviceLanguageName) : LanguageState.nativeName(code)
    }

    private func currencyLabel(_ option: AppCurrency) -> String {
        "\(option.symbol)  \(option.displayName(locale: L10n.locale)) (\(option.code))"
    }

    /// Etiketi ve seçili değeri gösteren satır; dokununca altında seçenek listesi açılır.
    private func field<Options: View>(_ label: String, value: String, section: SetupSection,
                                      @ViewBuilder options: () -> Options) -> some View {
        let isOpen = expanded == section
        let list = options()
        return VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded = isOpen ? nil : section }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label)
                            .font(.system(size: 12))
                            .foregroundStyle(GFColor.textSecondary)
                        Text(value)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(GFColor.textPrimary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .foregroundStyle(GFColor.textSecondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                ScrollView {
                    LazyVStack(spacing: 4) { list }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                }
                .frame(height: 280)
            }
        }
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func row(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 14, weight: selected ? .bold : .regular))
                    .foregroundStyle(selected ? GFColor.accent : GFColor.textPrimary)
                    .multilineTextAlignment(.leading)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(GFColor.accent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
