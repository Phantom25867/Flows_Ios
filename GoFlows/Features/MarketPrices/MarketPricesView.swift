import SwiftUI

// MARK: - Biçimlendirme

/// Market fiyatları ekranlarında ortak metinler.
enum MarketPriceFormat {
    static var nowMillis: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// Fiyat, kaydın kendi para biriminde; ortak liste kişisel tutar olmadığı için gizlilik modunda da gösterilir.
    static func price(_ entry: MarketPrices.IndexEntry) -> String {
        Money.format(entry.price, currency: AppCurrency.fromCode(entry.currency) ?? MoneyPreferences.main, ignorePrivacy: true)
    }

    static func chain(_ entry: MarketPrices.IndexEntry) -> String {
        MarketPrices.chainDisplayName(entry.chain, storeName: entry.storeName)
    }

    /// "Bugün" ya da "3 gün önce".
    static func age(_ entry: MarketPrices.IndexEntry) -> String {
        let days = MarketPrices.daysAgo(entry.observedAt, now: nowMillis)
        return days == 0 ? L("market_prices_today") : LP("market_prices_days_ago", days, days)
    }

    /// Kalan tarama hakkı satırı ("Bu ay 7 ücretsiz + 3 kazanılmış"); sınırsızsa ona göre.
    @MainActor
    static func credits(_ repo: MarketPriceRepository) -> String {
        guard let free = repo.freeScansLeft else { return L("scan_credits_unlimited") }
        return L("scan_credits_detail", free, repo.earnedScansLeft)
    }
}

// MARK: - Fiyat listesi

/// Ortak fiyat listesi: ürün ara (ürün anahtarı ön eki), ürün başına zincir fiyatları ucuzdan pahalıya ve tarih.
struct MarketPricesView: View {
    let store: FinanceStore
    /// Raf etiketi ekleme isteği (sayfa kapanınca etiket akışı açılır).
    var onAddLabel: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var products: [MarketPriceRepository.ProductPrices] = []
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(MarketPriceFormat.credits(store.marketPrices))
                        .font(.footnote)
                        .foregroundStyle(GFColor.textSecondary)
                        .listRowBackground(GFColor.card)
                }

                if loading && products.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView().tint(GFColor.accent)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                } else if failed {
                    message(L("ios_market_prices_load_failed"))
                } else if products.isEmpty {
                    message(L("market_prices_empty"))
                } else {
                    ForEach(products) { product in
                        Section {
                            ForEach(product.entries, id: \.key) { entry in
                                row(entry)
                                    .listRowBackground(GFColor.card)
                            }
                        } header: {
                            Text(product.productName)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(GFColor.background.ignoresSafeArea())
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("market_prices_search"))
            .autocorrectionDisabled()
            .navigationTitle(L("market_prices_title"))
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
            // Yazarken her harfte sorgu atılmaz; kısa bir bekleme sonrası aranır.
            .task(id: query) {
                if !products.isEmpty || failed { try? await Task.sleep(nanoseconds: 350_000_000) }
                guard !Task.isCancelled else { return }
                await load()
            }
            .refreshable { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let result = try await store.marketPrices.search(query)
            guard !Task.isCancelled else { return }
            products = result
            failed = false
        } catch {
            guard !Task.isCancelled else { return }
            products = []
            failed = true
        }
    }

    private func row(_ entry: MarketPrices.IndexEntry) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(MarketPriceFormat.chain(entry)).font(.subheadline.weight(.semibold)).foregroundStyle(GFColor.textPrimary)
                Text(MarketPriceFormat.age(entry)).font(.caption).foregroundStyle(GFColor.textSecondary)
            }
            Spacer(minLength: 8)
            Text(MarketPriceFormat.price(entry)).font(.subheadline.weight(.bold)).foregroundStyle(GFColor.green)
        }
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
