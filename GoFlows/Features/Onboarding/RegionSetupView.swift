import StoreKit
import SwiftUI

/// İlk açılışta bölgesel ayarlar (Android `RegionSetupDialog`): önce ülke, sonra para birimi.
/// Uygulamanın indirildiği App Store ülkesi seçili ve listenin başında gelir; desteklenmiyorsa cihaz bölgesi.
/// Para birimi adımında seçilen ülkenin para birimi seçili ve başta, kalanı kullanım sırasıyla.
struct RegionSetupView: View {
    let store: FinanceStore

    private enum Step { case country, currency }

    @State private var step: Step = .country
    @State private var guessed: AppCountry = AppCountry.deviceDefault()
    @State private var country: AppCountry = AppCountry.deviceDefault()
    @State private var currency: AppCurrency = AppCountry.deviceDefault().defaultCurrency
    @State private var touched = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    switch step {
                    case .country:
                        ForEach(AppCountry.sorted(for: L10n.locale).pinnedFirst(guessed)) { option in
                            row(option.displayName(locale: L10n.locale), selected: option == country) {
                                country = option
                                touched = true
                            }
                        }
                    case .currency:
                        ForEach(AppCurrency.pickerOrder(pinned: country.defaultCurrency)) { option in
                            row("\(option.symbol)  \(option.displayName(locale: L10n.locale)) (\(option.code))",
                                selected: option == currency) {
                                currency = option
                            }
                        }
                    }
                } header: {
                    Text(L(step == .country ? "region_setup_country_hint" : "region_setup_currency_hint"))
                        .textCase(nil)
                        .foregroundStyle(GFColor.textSecondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(GFColor.surface.ignoresSafeArea())
            .navigationTitle(L(step == .country ? "ulke_secin" : "para_birimi_secin"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step == .currency {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("geri")) { step = .country }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L(step == .country ? "devam_et" : "tamam")) {
                        switch step {
                        case .country:
                            // Ülke değişince önerilen para birimi de o ülkeninki olur.
                            currency = country.defaultCurrency
                            step = .currency
                        case .currency:
                            store.completeRegionSetup(country: country, currency: currency)
                        }
                    }
                    .bold()
                }
            }
        }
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

    private func row(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(selected ? GFColor.accent : GFColor.textPrimary)
                    .fontWeight(selected ? .semibold : .regular)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(GFColor.accent)
                }
            }
            .contentShape(Rectangle())
        }
    }
}
