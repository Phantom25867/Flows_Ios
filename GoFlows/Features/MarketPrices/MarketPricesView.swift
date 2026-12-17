import SwiftUI

// MARK: - Biçimlendirme

/// Market fiyatları ekranlarında ortak metinler.
enum MarketPriceFormat {
    static var nowMillis: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// Fiyat, kaydın kendi para biriminde; ortak liste kişisel tutar olmadığı için gizlilik modunda da gösterilir.
    static func price(_ value: Double, currency: String) -> String {
        Money.format(value, currency: AppCurrency.fromCode(currency) ?? MoneyPreferences.main, ignorePrivacy: true)
    }

    static func price(_ entry: MarketPrices.IndexEntry) -> String { price(entry.price, currency: entry.currency) }

    static func chain(_ entry: MarketPrices.IndexEntry) -> String {
        MarketPrices.chainDisplayName(entry.chain, storeName: entry.storeName)
    }

    /// "Bugün" ya da "3 gün önce".
    static func age(_ observedAt: Int64) -> String {
        let days = MarketPrices.daysAgo(observedAt, now: nowMillis)
        return days == 0 ? L("market_prices_today") : LP("market_prices_days_ago", days, days)
    }

    static func age(_ entry: MarketPrices.IndexEntry) -> String { age(entry.observedAt) }

    /// Kalan tarama hakkı satırı ("Bu ay 7 ücretsiz + 3 kazanılmış"); sınırsızsa ona göre.
    @MainActor
    static func credits(_ repo: MarketPriceRepository) -> String {
        guard let free = repo.freeScansLeft else { return L("scan_credits_unlimited") }
        return L("scan_credits_detail", free, repo.earnedScansLeft)
    }
}

// MARK: - Şehir ayarı

extension View {
    /// "Şehir" alanı (Ayarlar ve Ürünler ekranı): metin penceresiyle düzenlenir; boş bırakılırsa tüm şehirler.
    /// Değer `settings/preferences.city` olarak eşitlenir (en çok 40 karakter).
    func cityEditor(isPresented: Binding<Bool>, store: FinanceStore) -> some View {
        modifier(CityEditorModifier(isPresented: isPresented, store: store))
    }
}

private struct CityEditorModifier: ViewModifier {
    @Binding var isPresented: Bool
    let store: FinanceStore
    @State private var draft = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, presented in
                if presented { draft = store.settings.city }
            }
            .alert(L("products_city"), isPresented: $isPresented) {
                TextField(L("products_city"), text: $draft)
                    .textInputAutocapitalization(.words)
                Button(L("iptal"), role: .cancel) {}
                Button(L("tamam")) {
                    store.settings.city = CloudSettings.cleanCity(draft) ?? ""
                }
            } message: {
                Text(L("products_city_hint"))
            }
    }
}

// MARK: - Ürünler (arama)

/// Ürünler ekranı: ortak havuzda ve telefondaki son 30 günün fiyatlarında ürün arar (hangi markette, hangi tarihte,
/// kaç para). Şehir ayarı varsa önce o şehirde, sonuç yoksa tüm şehirlerde aranır. Kullanıcının kendi kayıtları
/// "Senin" rozetiyle gösterilir. Araç çubuğunda "Etiket ekle".
struct MarketPricesView: View {
    let store: FinanceStore
    /// Raf etiketi ekleme isteği (sayfa kapanınca etiket akışı açılır).
    var onAddLabel: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var searchActive = false
    @State private var result: MarketPriceRepository.SearchResult?
    @State private var loading = false
    @State private var failed = false
    @State private var editingCity = false

    private var city: String? { CloudSettings.cleanCity(store.settings.city) }
    private var hasQuery: Bool { !MarketPrices.searchWords(query).isEmpty }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    cityChip
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                }

                if !hasQuery {
                    message(L("products_start"))
                } else if loading && result == nil {
                    HStack {
                        Spacer()
                        ProgressView().tint(GFColor.accent)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                } else if failed {
                    message(L("ios_market_prices_load_failed"))
                } else if let result, !result.rows.isEmpty {
                    Section {
                        ForEach(result.rows) { row in
                            rowView(row).listRowBackground(GFColor.card)
                        }
                    } header: {
                        sectionHeader(allCities: result.allCities)
                    }
                } else {
                    message(L("products_empty"))
                }

                if store.marketPrices.creditsLoaded && store.marketPrices.freeScansLeft != nil {
                    Section {
                        Text(MarketPriceFormat.credits(store.marketPrices))
                            .font(.footnote)
                            .foregroundStyle(GFColor.textSecondary)
                            .listRowBackground(GFColor.card)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(GFColor.background.ignoresSafeArea())
            .searchable(text: $query, isPresented: $searchActive,
                        placement: .navigationBarDrawer(displayMode: .always), prompt: L("products_search_hint"))
            .autocorrectionDisabled()
            .navigationTitle(L("products_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("kapat")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        dismiss()
                        onAddLabel()
                    } label: {
                        Label(L("market_prices_add_label"), systemImage: "tag")
                    }
                }
            }
            // Karttan açılınca odak arama kutusunda olur.
            .task {
                try? await Task.sleep(nanoseconds: 350_000_000)
                searchActive = true
            }
            // Yazarken her harfte sorgu atılmaz; kısa bir bekleme sonrası aranır. Şehir değişince yeniden aranır.
            .task(id: SearchKey(query: query, city: city)) {
                guard hasQuery else {
                    result = nil
                    failed = false
                    return
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled else { return }
                await load()
            }
            .refreshable { await load() }
            .cityEditor(isPresented: $editingCity, store: store)
        }
    }

    private struct SearchKey: Equatable {
        let query: String
        let city: String?
    }

    @ViewBuilder
    private func sectionHeader(allCities: Bool) -> some View {
        if allCities {
            Text(L("products_all_cities"))
        } else if let city {
            Text(L("products_in_city", city))
        }
    }

    /// Şehir çipi: ayar boşsa "Şehir seç", doluysa şehrin adı; dokununca düzenlenir.
    private var cityChip: some View {
        Button {
            editingCity = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse")
                Text(city ?? L("products_city_select")).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(city == nil ? GFColor.textSecondary : GFColor.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(GFColor.card, in: Capsule())
            .overlay(Capsule().stroke(city == nil ? GFColor.divider : GFColor.accent.opacity(0.5)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("products_city") + ": " + (city ?? L("products_city_select")))
    }

    private func load() async {
        guard hasQuery else { return }
        loading = true
        defer { loading = false }
        do {
            let found = try await store.marketPrices.searchProducts(query, city: city)
            guard !Task.isCancelled else { return }
            result = found
            failed = false
        } catch {
            guard !Task.isCancelled else { return }
            result = nil
            failed = true
        }
    }

    /// Satır: ürün adı, market, tarih ve (kullanıcının şehrinden farklıysa) şehir; sağda fiyat ve "Senin" rozeti.
    private func rowView(_ row: MarketPrices.SearchRow) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.productName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GFColor.textPrimary)
                    .lineLimit(2)
                Text(details(row))
                    .font(.caption)
                    .foregroundStyle(GFColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(MarketPriceFormat.price(row.price, currency: row.currency))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(GFColor.green)
                if row.isMine {
                    Text(L("products_mine"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(GFColor.onAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(GFColor.accent, in: Capsule())
                }
            }
        }
    }

    private func details(_ row: MarketPrices.SearchRow) -> String {
        var parts = [MarketPrices.chainDisplayName(row.chain, storeName: row.storeName), MarketPriceFormat.age(row.observedAt)]
        if let rowCity = row.city, MarketPrices.cityKey(rowCity) != MarketPrices.cityKey(city) {
            parts.append(rowCity)
        }
        return parts.joined(separator: " · ")
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(GFColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .multilineTextAlignment(.center)
            .padding(.vertical, 24)
            .listRowBackground(Color.clear)
    }
}
