import SwiftUI

// MARK: - Kayıt yardımcıları

extension AssetRecord {
    var assetKind: AssetKind { AssetKind.fromStorage(kind) }
    var priceSource: PriceSource { PriceSource.fromStorage(source) ?? .YAHOO }
    var assetUnit: AssetUnit { AssetUnit.fromStorage(unit) }

    var info: AssetInfo { AssetInfo(id: id, kind: assetKind, source: priceSource, symbol: symbol, currencyCode: currencyCode) }

    var draft: AssetDraft {
        AssetDraft(kind: assetKind, source: priceSource, symbol: symbol, name: name, unit: assetUnit, currencyCode: currencyCode)
    }

    func priceRequest(fallbackCurrency: String) -> PriceRequest { draft.priceRequest(fallbackCurrency: fallbackCurrency) }
}

extension AssetTradeRecord {
    var info: TradeRecordInfo {
        TradeRecordInfo(id: id, assetId: assetId, side: TradeSide.fromStorage(side), quantity: quantity, unitPrice: unitPrice,
                        timestamp: timestamp, accountId: accountId, cashAmount: cashAmount)
    }
}

extension AssetDraft {
    /// Altın ürünlerinin adı arayüz dilinde çözülür; hisse ve kriptoda kaynaktan gelen ad kullanılır.
    var displayName: String {
        if let product = MetalCatalog.byId(symbol) { return L(product.nameKey) }
        return name.isEmpty ? symbol : name
    }

    var subtitle: String {
        switch source {
        case .YAHOO: return symbol
        case .COINGECKO: return L("inv_kind_crypto")
        default: return kind == .SILVER ? L("inv_kind_silver") : L("inv_kind_gold")
        }
    }
}

extension AssetKind {
    var symbol: String {
        switch self {
        case .GOLD, .SILVER: return "circle.circle.fill"
        case .STOCK: return "chart.line.uptrend.xyaxis"
        case .CRYPTO: return "bitcoinsign.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .GOLD: return GFColor.gold
        case .SILVER: return Color(hex: GFColor.isLight ? "#64748B" : "#C0C7D1")
        case .STOCK: return Color(hex: GFColor.isLight ? "#0284C7" : "#38BDF8")
        case .CRYPTO: return Color(hex: GFColor.isLight ? "#D97706" : "#F7931A")
        }
    }
}

// MARK: - Biçimlendirme

enum InvestmentFormat {
    /// Miktar: en fazla 8 ondalık, binlik ayraçlı ("1.250", "0,0035").
    static func quantity(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = MoneyPreferences.locale
        formatter.maximumFractionDigits = 8
        formatter.minimumFractionDigits = 0
        formatter.roundingMode = .halfUp
        return formatter.string(from: NSNumber(value: value.isFinite ? value : 0)) ?? "\(value)"
    }

    /// Miktar ve birimi ("2 adet", "10,5 gram"); kripto biriminde yalnızca sayı yazılır.
    static func quantity(_ value: Double, unit: AssetUnit) -> String {
        guard let key = unit.labelKey else { return quantity(value) }
        return "\(quantity(value)) \(L(key))"
    }

    /// Herhangi bir ISO birimde tutar. Listede olmayan birimler kodla yazılır; küçük fiyatlarda (kripto) daha çok ondalık gösterilir.
    static func money(_ amount: Double, code: String, precise: Bool = false) -> String {
        if MoneyPreferences.hidden { return "•••••" }
        let currency = AppCurrency.fromCode(code)
        let absolute = abs(amount)
        if let currency, !precise || absolute >= 1 { return Money.format(absolute, currency: currency) }
        let digits: Int
        if !precise { digits = currency?.fractionDigits ?? 2 }
        else if absolute >= 1 { digits = 2 }
        else if absolute >= 0.01 { digits = 4 }
        else { digits = 8 }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = MoneyPreferences.locale
        formatter.minimumFractionDigits = min(digits, 2)
        formatter.maximumFractionDigits = digits
        formatter.roundingMode = .halfUp
        let number = formatter.string(from: NSNumber(value: absolute)) ?? "\(absolute)"
        return currency.map { "\($0.symbol)\(number)" } ?? "\(number) \(code)"
    }

    static func signedMoney(_ amount: Double, code: String) -> String {
        let text = money(amount, code: code)
        if MoneyPreferences.hidden || abs(amount) < 0.005 { return text }
        return (amount > 0 ? "+" : "−") + text
    }

    /// İşaretli yüzde; yüzde işaretinin yeri dile göre değişir (tr "%1,25", en "1.25%").
    static func signedPercent(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.locale = L10n.locale
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let number = formatter.string(from: NSNumber(value: abs(value) / 100)) ?? ""
        let sign = value > 0.004 ? "+" : (value < -0.004 ? "−" : "")
        return sign + number
    }

    /// Fiyatı düzenleme alanına ülkenin binlik ayracıyla yazar: 1'in altındaki fiyatlarda 8 ondalığa kadar.
    static func input(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = MoneyPreferences.locale
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = abs(value) < 1 ? 8 : 2
        formatter.roundingMode = .halfUp
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func profitColor(_ value: Double?) -> Color {
        guard let value else { return GFColor.textSecondary }
        if value > 0.004 { return GFColor.green }
        if value < -0.004 { return GFColor.red }
        return GFColor.textSecondary
    }
}

// MARK: - Yatırımlar ekranı

private enum InvestmentSheet: Identifiable {
    case add
    case detail(String)
    case trade(AssetDraft, TradeSide)

    var id: String {
        switch self {
        case .add: return "add"
        case .detail(let id): return "detail_\(id)"
        case .trade(let draft, let side): return "trade_\(draft.id)_\(side.rawValue)"
        }
    }
}

/// Yatırımlar ekranı (Android `InvestmentsScreen`): tam ekran sayfa; geri oku + başlık + yenile + "+",
/// portföy kartı, varlık kartları, "Varlık ekle" satırı, kapanan pozisyonlar ve fiyat kaynakları.
struct InvestmentsView: View {
    let store: FinanceStore
    /// Geri okunun yaptığı iş; verilmezse sayfa kendini kapatır (sheet ya da fullScreenCover).
    var onBack: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var sheet: InvestmentSheet?

    private func close() {
        if let onBack { onBack() } else { dismiss() }
    }

    var body: some View {
        let holdings = store.holdings
        let summary = Portfolio.summarize(holdings)
        let recordsById = Dictionary(store.assets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let visible = holdings.filter { $0.isOpen || $0.trades.isEmpty }
        let closed = holdings.filter { !$0.isOpen && !$0.trades.isEmpty }

        GFDetailFrame(title: L("inv_title"), onBack: close, trailing: { headerActions }) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    PortfolioCard(summary: summary, mainCode: store.mainCurrency.code)

                    if holdings.isEmpty {
                        Text(L("inv_empty"))
                            .font(.system(size: 14))
                            .foregroundStyle(GFColor.textSecondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 8)
                    }

                    ForEach(visible, id: \.asset.id) { holding in
                        if let record = recordsById[holding.asset.id] {
                            Button { sheet = .detail(record.id) } label: {
                                HoldingRow(holding: holding, draft: record.draft)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    GFAddRowButton(title: L("inv_add")) { sheet = .add }

                    if !closed.isEmpty {
                        Text(L("inv_closed_section"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(GFColor.textSecondary)
                            .padding(.top, 6)
                            .padding(.leading, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(closed, id: \.asset.id) { holding in
                            if let record = recordsById[holding.asset.id] {
                                Button { sheet = .detail(record.id) } label: {
                                    HoldingRow(holding: holding, draft: record.draft, dimmed: true)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        if store.prices.lastRefreshFailed {
                            Text(L("inv_refresh_failed")).font(.system(size: 12)).foregroundStyle(GFColor.orange)
                        }
                        if store.prices.lastRefreshMillis > 0 {
                            Text(L("inv_updated", Date(millis: store.prices.lastRefreshMillis)
                                .formatted(.dateTime.hour().minute().locale(L10n.locale))))
                                .font(.system(size: 11)).foregroundStyle(GFColor.textSecondary)
                        }
                        Text(L("inv_sources")).font(.system(size: 11)).foregroundStyle(GFColor.textSecondary)
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 6)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
            .refreshable { await store.refreshPrices(force: true) }
        }
        .task(id: store.assets.map(\.id)) { await store.refreshPrices() }
        .sheet(item: $sheet) { current in
            switch current {
            case .add:
                AddInvestmentView(store: store) { draft in
                    sheet = nil
                    // Ekleme sayfası kapanınca alım düzenleyici açılır.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { sheet = .trade(draft, .BUY) }
                }
            case .detail(let assetId):
                AssetDetailView(store: store, assetId: assetId) { draft, side in
                    sheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { sheet = .trade(draft, side) }
                }
            case .trade(let draft, let side):
                TradeEditorView(store: store, draft: draft, side: side)
            }
        }
    }

    /// Başlığın sağı: yenileme (sürerken gösterge) ve varlık ekleme.
    @ViewBuilder
    private var headerActions: some View {
        if store.prices.isRefreshing {
            ProgressView()
                .tint(GFColor.accent)
                .frame(width: 44, height: 44)
        } else {
            Button {
                Task { await store.refreshPrices(force: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(GFColor.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.assets.isEmpty)
            .opacity(store.assets.isEmpty ? 0.4 : 1)
            .accessibilityLabel(L("inv_refresh"))
        }
        Button { sheet = .add } label: {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("inv_add"))
    }
}

/// Portföy kartı (Android `PortfolioCard`).
private struct PortfolioCard: View {
    let summary: PortfolioSummary
    let mainCode: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("inv_total")).font(.system(size: 13)).foregroundStyle(GFColor.textSecondary)
            Text((summary.approximate ? "≈ " : "") + Money.format(summary.total))
                .font(.system(size: 28, weight: .heavy)).foregroundStyle(GFColor.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
            if summary.count > 0 {
                HStack(spacing: 4) {
                    Text(L("inv_profit") + ":").foregroundStyle(GFColor.textSecondary)
                    Text(InvestmentFormat.signedMoney(summary.profit, code: mainCode)
                         + (summary.profitPercent.map { "  (\(InvestmentFormat.signedPercent($0)))" } ?? ""))
                        .bold()
                        .foregroundStyle(InvestmentFormat.profitColor(summary.profit))
                }
                .font(.system(size: 13))
                Text(LP("inv_count", summary.count) + (summary.approximate ? " · " + L("inv_approx") : ""))
                    .font(.system(size: 12)).foregroundStyle(GFColor.textSecondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Varlık kartı (Android `HoldingRow`): tür simgesi, ad, "miktar · birim fiyat", değer ve kâr yüzdesi
/// (kapalı pozisyonda günlük değişim). Kapanan pozisyon soluk görünür.
private struct HoldingRow: View {
    let holding: Holding
    let draft: AssetDraft
    var dimmed = false

    var body: some View {
        let color = draft.kind.color
        HStack(spacing: 12) {
            Image(systemName: draft.kind.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(color.opacity(dimmed ? 0.5 : 1))
                .frame(width: 42, height: 42)
                .background(color.opacity(dimmed ? 0.08 : 0.18), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.displayName)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(dimmed ? GFColor.textSecondary : GFColor.textPrimary)
                    .lineLimit(1)
                Text(InvestmentFormat.quantity(holding.position.quantity, unit: draft.unit) + " · "
                     + (holding.unitPrice.map { InvestmentFormat.money($0, code: draft.currencyCode, precise: true) } ?? "—"))
                    .font(.system(size: 12)).foregroundStyle(GFColor.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(holding.value.map { InvestmentFormat.money($0, code: draft.currencyCode) } ?? "—")
                    .font(.system(size: 15, weight: .heavy)).lineLimit(1)
                    .foregroundStyle(dimmed ? GFColor.textSecondary : GFColor.textPrimary)
                if let percent = holding.profitPercent, holding.isOpen {
                    Text(InvestmentFormat.signedPercent(percent)).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(InvestmentFormat.profitColor(percent))
                } else if let change = holding.changePercent {
                    Text(L("inv_today", InvestmentFormat.signedPercent(change))).font(.system(size: 12))
                        .foregroundStyle(InvestmentFormat.profitColor(change))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Varlık ekleme

private struct AddInvestmentView: View {
    enum Tab: CaseIterable { case metals, stocks, crypto }

    let store: FinanceStore
    let onPick: (AssetDraft) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .metals
    @State private var query = ""
    @State private var results: [AssetSearchResult] = []
    @State private var searching = false
    @State private var failed = false

    var body: some View {
        let mainCode = store.mainCurrency.code
        let products = MetalCatalog.forCountry(store.country)
        NavigationStack {
            List {
                Section {
                    Picker("", selection: $tab) {
                        Text(L("inv_tab_metals")).tag(Tab.metals)
                        Text(L("inv_tab_stocks")).tag(Tab.stocks)
                        Text(L("inv_tab_crypto")).tag(Tab.crypto)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }

                switch tab {
                case .metals:
                    Section {
                        ForEach(products) { product in
                            let draft = AssetDraft.metal(product, mainCode: mainCode)
                            let price = Portfolio.unitPrice(for: draft.info, currency: draft.currencyCode,
                                                            quotes: store.prices.quotes, rates: store.rates.rates)
                            PickRow(kind: product.kind, title: L(product.nameKey),
                                    subtitle: product.unit.labelKey.map { L($0) } ?? "",
                                    trailing: price.map { InvestmentFormat.money($0, code: draft.currencyCode) } ?? "") {
                                onPick(draft)
                            }
                        }
                    }
                    .listRowBackground(GFColor.card)
                case .stocks, .crypto:
                    Section {
                        let list = tab == .crypto && query.trimmingCharacters(in: .whitespaces).isEmpty ? AssetDraft.popularCrypto : results
                        if searching {
                            HStack { Spacer(); ProgressView(); Spacer() }
                        } else if failed {
                            Text(L("inv_search_failed")).foregroundStyle(GFColor.orange).font(.footnote)
                        } else if list.isEmpty && !query.trimmingCharacters(in: .whitespaces).isEmpty {
                            Text(L("inv_no_results")).foregroundStyle(GFColor.textSecondary).font(.footnote)
                        } else {
                            ForEach(list) { result in
                                let isStock = tab == .stocks
                                PickRow(kind: isStock ? .STOCK : .CRYPTO, title: result.name,
                                        subtitle: isStock ? "\(result.symbol) · \(result.exchange)" : result.exchange,
                                        trailing: "") {
                                    onPick(isStock ? .stock(result) : .crypto(result, mainCode: mainCode))
                                }
                            }
                        }
                    } header: {
                        if tab == .crypto && query.trimmingCharacters(in: .whitespaces).isEmpty { Text(L("inv_popular")) }
                    }
                    .listRowBackground(GFColor.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(GFColor.surface.ignoresSafeArea())
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: tab == .crypto ? L("inv_search_crypto_hint") : L("inv_search_stock_hint"))
            .navigationTitle(L("inv_add"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("kapat")) { dismiss() } }
            }
            .task(id: store.country) {
                // Katalog fiyatları listede görünsün diye önceden alınır.
                await store.prices.refresh(products.map { AssetDraft.metal($0, mainCode: mainCode).priceRequest(fallbackCurrency: mainCode) })
            }
            .task(id: "\(tab)|\(query)") { await search() }
            .onChange(of: tab) { _, _ in query = "" }
        }
    }

    private func search() async {
        failed = false
        let text = query.trimmingCharacters(in: .whitespaces)
        guard tab != .metals, !text.isEmpty else {
            results = []
            searching = false
            return
        }
        // Yazarken her harfte istek atılmasın.
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled else { return }
        searching = true
        defer { searching = false }
        do {
            if tab == .stocks {
                results = StockMarkets.rank(try await PriceRepository.searchStocks(text), country: store.country) { $0.symbol }
            } else {
                results = try await PriceRepository.searchCrypto(text)
            }
        } catch {
            if !Task.isCancelled {
                failed = true
                results = []
            }
        }
    }
}

private struct PickRow: View {
    let kind: AssetKind
    let title: String
    let subtitle: String
    let trailing: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: kind.symbol).foregroundStyle(kind.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(GFColor.textPrimary).lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.caption2).foregroundStyle(GFColor.textSecondary).lineLimit(1)
                    }
                }
                Spacer()
                if !trailing.isEmpty {
                    Text(trailing).font(.footnote.bold()).foregroundStyle(GFColor.textPrimary).lineLimit(1)
                }
            }
        }
    }
}

// MARK: - Alım / satım

private struct TradeEditorView: View {
    let store: FinanceStore
    let draft: AssetDraft
    let side: TradeSide

    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var quantityText = ""
    @State private var priceText = ""
    @State private var priceEdited = false
    @State private var linkAccount = false
    @State private var accountId: String?

    /// Hissenin birimi kayıtlı değilse (yeni hisse) fiyatın geldiği birim kullanılır.
    private var currency: String {
        if !draft.currencyCode.isEmpty { return draft.currencyCode }
        let key = InvestmentValuation.priceKey(source: draft.source, symbol: draft.symbol)
        return store.prices.quote(source: key.source, symbol: key.symbol, currency: store.mainCurrency.code)?.currency ?? ""
    }

    /// Alımda kuyumcunun satış fiyatı, satışta alış fiyatı önerilir.
    private var suggested: Double? {
        var info = draft
        info.currencyCode = currency
        return Portfolio.unitPrice(for: info.info, currency: currency, quotes: store.prices.quotes,
                                   rates: store.rates.rates, useAsk: side == .BUY)
    }

    /// Kayıtlı varlıkta eldeki miktar (satış sınırı).
    private var available: Double {
        let record = store.assets.first {
            $0.source == draft.source.rawValue && $0.symbol == draft.symbol && $0.currencyCode == draft.currencyCode
        }
        guard let record else { return 0 }
        return store.holdings.first { $0.asset.id == record.id }?.position.quantity ?? 0
    }

    var body: some View {
        let quantity = parseDecimalInput(quantityText)
        let price = Money.parsePriceInput(priceText)
        let total = quantity.flatMap { q in price.map { q * $0 } }
        let held = available
        let tooMuch = side == .SELL && (quantity ?? 0) > held + Position.epsilon
        let accounts = store.activeAccounts
        let account = store.account(accountId)
        let cash: Double? = {
            guard linkAccount, let total, let account, !currency.isEmpty else { return nil }
            return Portfolio.converter(store.rates.rates)(total, currency, account.currencyCode)
                .map { Money.round($0, fractionDigits: account.currency.fractionDigits) }
        }()
        let canSave = quantity != nil && price != nil && !currency.isEmpty && !tooMuch && (!linkAccount || cash != nil)

        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 10) {
                        CategoryIcon(symbol: draft.kind.symbol, color: draft.kind.color)
                        Group {
                            if let suggested {
                                Text(L("inv_current_price", InvestmentFormat.money(suggested, code: currency, precise: true)))
                            } else if loading {
                                Text(L("inv_price_loading"))
                            } else {
                                Text(L("inv_price_unavailable")).foregroundStyle(GFColor.orange)
                            }
                        }
                        .font(.footnote).foregroundStyle(GFColor.textSecondary)
                    }
                    if side == .SELL {
                        Text(L("inv_available", InvestmentFormat.quantity(held, unit: draft.unit)))
                            .font(.footnote).foregroundStyle(GFColor.textSecondary)
                    }
                }

                Section {
                    TextField(L("inv_quantity") + (draft.unit.labelKey.map { " (\(L($0)))" } ?? ""), text: $quantityText)
                        .keyboardType(.decimalPad)
                    HStack {
                        TextField(L("inv_unit_price"), text: Binding(get: { priceText }, set: {
                            priceText = $0
                            priceEdited = true
                        }))
                        .keyboardType(.decimalPad)
                        Text(currency).foregroundStyle(GFColor.textSecondary)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if tooMuch { Text(L("inv_sell_too_much")).foregroundStyle(GFColor.red) }
                        if let total, !currency.isEmpty {
                            Text(L("inv_total_amount", InvestmentFormat.money(total, code: currency))).bold()
                        }
                    }
                }

                if !accounts.isEmpty {
                    Section {
                        Toggle(isOn: $linkAccount) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("inv_link_account"))
                                Text(L("inv_link_account_hint")).font(.caption).foregroundStyle(GFColor.textSecondary)
                            }
                        }
                        .tint(GFColor.accent)
                        if linkAccount {
                            Picker(L("acc_field"), selection: $accountId) {
                                ForEach(accounts, id: \.id) { Text("\($0.displayName) (\($0.currencyCode))").tag(Optional($0.id)) }
                            }
                            if let cash, let account {
                                Text(L(side == .BUY ? "inv_cash_out" : "inv_cash_in", Money.format(cash, currency: account.currency)))
                                    .font(.footnote).foregroundStyle(GFColor.textSecondary)
                            } else if total != nil {
                                Text(L("inv_no_rate")).font(.footnote).foregroundStyle(GFColor.orange)
                            }
                        }
                    }
                }
            }
            .navigationTitle(L(side == .BUY ? "inv_buy_title" : "inv_sell_title", draft.displayName))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("vazgec")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("kaydet")) {
                        guard let quantity, let price else { return }
                        var target = draft
                        target.currencyCode = currency
                        store.saveTrade(asset: target, side: side, quantity: side == .SELL ? min(quantity, held) : quantity,
                                        unitPrice: price, accountId: linkAccount ? accountId : nil, cashAmount: linkAccount ? cash : nil)
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
            .task {
                if accountId == nil { accountId = store.activeAccounts.first?.id }
                loading = true
                await store.prices.refresh([draft.priceRequest(fallbackCurrency: store.mainCurrency.code)])
                loading = false
            }
            .onChange(of: suggested) { _, value in applySuggestion(value) }
            .onAppear { applySuggestion(suggested) }
        }
    }

    private func applySuggestion(_ value: Double?) {
        if !priceEdited, let value { priceText = InvestmentFormat.input(value) }
    }
}

// MARK: - Varlık ayrıntısı

private struct AssetDetailView: View {
    let store: FinanceStore
    let assetId: String
    let onTrade: (AssetDraft, TradeSide) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Group {
                if let record = store.assetRecord(assetId), let holding = store.holdings.first(where: { $0.asset.id == assetId }) {
                    content(record: record, holding: holding)
                } else {
                    Color.clear.onAppear { dismiss() }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("kapat")) { dismiss() } }
            }
        }
    }

    private func content(record: AssetRecord, holding: Holding) -> some View {
        let draft = record.draft
        let code = record.currencyCode
        let position = holding.position
        let accountsById = Dictionary(store.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return List {
            Section {
                HStack(spacing: 12) {
                    CategoryIcon(symbol: draft.kind.symbol, color: draft.kind.color, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(draft.displayName).font(.headline).foregroundStyle(GFColor.textPrimary).lineLimit(2)
                        Text(draft.subtitle).font(.caption).foregroundStyle(GFColor.textSecondary)
                    }
                }
                HStack(spacing: 10) {
                    if position.quantity > 0 {
                        Button(L("inv_sell")) { onTrade(draft, .SELL) }
                            .buttonStyle(.bordered).tint(GFColor.orange).frame(maxWidth: .infinity)
                    }
                    Button(L("inv_buy")) { onTrade(draft, .BUY) }
                        .buttonStyle(.borderedProminent).tint(GFColor.accent).frame(maxWidth: .infinity)
                }
            }
            .listRowBackground(GFColor.card)

            Section {
                DetailLine(label: L("inv_quantity"), value: InvestmentFormat.quantity(position.quantity, unit: draft.unit))
                if position.quantity > 0 {
                    DetailLine(label: L("inv_avg_cost"), value: InvestmentFormat.money(position.averageCost, code: code, precise: true))
                }
                DetailLine(label: L("inv_unit_price"),
                           value: holding.unitPrice.map { InvestmentFormat.money($0, code: code, precise: true) } ?? "—",
                           extra: holding.changePercent.map { L("inv_today", InvestmentFormat.signedPercent($0)) },
                           extraColor: InvestmentFormat.profitColor(holding.changePercent))
                if position.quantity > 0 {
                    DetailLine(label: L("inv_value"), value: holding.value.map { InvestmentFormat.money($0, code: code) } ?? "—")
                    DetailLine(label: L("inv_profit"),
                               value: holding.profit.map { InvestmentFormat.signedMoney($0, code: code) } ?? "—",
                               extra: holding.profitPercent.map { InvestmentFormat.signedPercent($0) },
                               extraColor: InvestmentFormat.profitColor(holding.profit),
                               valueColor: InvestmentFormat.profitColor(holding.profit))
                }
                if abs(position.realizedProfit) >= 0.005 {
                    DetailLine(label: L("inv_realized"), value: InvestmentFormat.signedMoney(position.realizedProfit, code: code),
                               valueColor: InvestmentFormat.profitColor(position.realizedProfit))
                }
            }
            .listRowBackground(GFColor.card)

            if !holding.trades.isEmpty {
                Section(L("inv_trades")) {
                    ForEach(holding.trades.sorted { $0.timestamp > $1.timestamp }, id: \.id) { trade in
                        VStack(alignment: .leading, spacing: 2) {
                            Text((trade.side == .SELL ? L("inv_trade_sell") : L("inv_trade_buy")) + " · "
                                 + Date(millis: trade.timestamp).formatted(.dateTime.day().month(.abbreviated).year().locale(L10n.locale)))
                                .font(.footnote.bold())
                                .foregroundStyle(trade.side == .SELL ? GFColor.orange : GFColor.green)
                            Text("\(InvestmentFormat.quantity(trade.quantity, unit: draft.unit)) × \(InvestmentFormat.money(trade.unitPrice, code: code, precise: true))")
                                .font(.caption).foregroundStyle(GFColor.textPrimary)
                            if let accountId = trade.accountId, let account = accountsById[accountId], let cash = trade.cashAmount {
                                Text("\(account.displayName): \(Money.format(cash, currency: account.currency))")
                                    .font(.caption2).foregroundStyle(GFColor.textSecondary)
                            }
                        }
                        .swipeActions {
                            Button(L("sil"), role: .destructive) { store.deleteTrade(trade.id) }
                        }
                    }
                }
                .listRowBackground(GFColor.card)
            }

            Section {
                Button(L("inv_delete_asset"), role: .destructive) { confirmDelete = true }
            }
            .listRowBackground(GFColor.card)
        }
        .scrollContentBackground(.hidden)
        .background(GFColor.surface.ignoresSafeArea())
        .navigationTitle(draft.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .alert(L("inv_delete_asset"), isPresented: $confirmDelete) {
            Button(L("sil"), role: .destructive) {
                store.deleteAsset(record.id)
                dismiss()
            }
            Button(L("vazgec"), role: .cancel) {}
        } message: {
            Text(L("inv_delete_asset_confirm", draft.displayName))
        }
    }
}

private struct DetailLine: View {
    let label: String
    let value: String
    var extra: String? = nil
    var extraColor: Color = GFColor.textSecondary
    var valueColor: Color = GFColor.textPrimary

    var body: some View {
        HStack {
            Text(label).font(.footnote).foregroundStyle(GFColor.textSecondary)
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(value).font(.subheadline.bold()).foregroundStyle(valueColor)
                if let extra { Text(extra).font(.caption2).foregroundStyle(extraColor) }
            }
        }
    }
}
