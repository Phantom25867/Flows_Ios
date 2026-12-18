import SwiftUI

/// Genel Bakış: harcama önerisi, özet kartlar ve son işlemler (Android `GenelBakisContent`).
/// Kartların değerleri Bütçe ekranıyla aynı hesaptan (`BudgetMath.snapshot`) gelir.
struct DashboardView: View {
    let store: FinanceStore
    let onSeeAll: () -> Void
    let onEdit: (TransactionItem) -> Void
    /// Hesaplar/Yatırımlar gibi kendi ekranı olan kartlara dokunulduğunda.
    var onOpenCard: (DashboardCardType) -> Void = { _ in }
    /// Raf etiketi ekleme isteği (Ürünler kartı artık arama ekranını açar; düğme arama ekranının araç çubuğundadır).
    var onAddLabel: () -> Void = {}

    @State private var showCardManager = false

    var body: some View {
        let display = store.displayTransactions
        let snapshot = store.snapshot()
        let figures = DashboardFigures(store: store, transactions: display, snapshot: snapshot)
        let visible = store.dashboardCards.filter(\.isVisible)

        ScrollView {
            VStack(spacing: 14) {
                if store.unconvertedCount > 0 {
                    RatesWarning(count: store.unconvertedCount)
                }

                SpendingSuggestionCard(snapshot: snapshot)

                cardRows(visible, figures: figures)

                RecentTransactionsCard(
                    items: Array(display.sorted { $0.timestampMillis > $1.timestampMillis }.prefix(3)),
                    store: store,
                    onSeeAll: onSeeAll,
                    onTap: onEdit
                )

                Button {
                    showCardManager = true
                } label: {
                    Label(L("kartlari_duzenle"), systemImage: "square.grid.2x2")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(GFColor.textSecondary)
                }
                .padding(.bottom, 90)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .background(GFColor.background.ignoresSafeArea())
        .refreshable {
            await store.refreshRates(force: true)
            if visible.contains(where: { $0.type == .marketPrices }) { await store.marketPrices.refreshCard(force: true) }
        }
        // Market fiyatları kartı görünürse son paylaşılan ürünlerin fiyatları okunur (5 dk'da bir).
        .task(id: visible.contains { $0.type == .marketPrices }) {
            if visible.contains(where: { $0.type == .marketPrices }) { await store.marketPrices.refreshCard() }
        }
        .sheet(isPresented: $showCardManager) {
            CardManagerView(store: store)
                .presentationDetents([.medium, .large])
        }
    }

    /// Geniş kart tek başına bir satır; dar kartlar ikişer ikişer dizilir.
    private func rows(of cards: [DashboardCardItem]) -> [[DashboardCardItem]] {
        var result: [[DashboardCardItem]] = []
        var pending: DashboardCardItem?
        for card in cards {
            if card.isExpanded {
                if let p = pending { result.append([p]); pending = nil }
                result.append([card])
            } else if let p = pending {
                result.append([p, card])
                pending = nil
            } else {
                pending = card
            }
        }
        if let p = pending { result.append([p]) }
        return result
    }

    @ViewBuilder
    private func cardRows(_ cards: [DashboardCardItem], figures: DashboardFigures) -> some View {
        VStack(spacing: 14) {
            ForEach(rows(of: cards), id: \.first!.id) { row in
                HStack(spacing: 12) {
                    ForEach(row) { card($0, figures: figures) }
                    if row.count == 1 && !row[0].isExpanded {
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private func card(_ card: DashboardCardItem, figures: DashboardFigures) -> some View {
        DashboardCardView(card: card, figures: figures, market: store.marketPrices, onAddLabel: onAddLabel)
            .frame(height: Self.height(of: card))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture { onOpenCard(card.type) }
            .contextMenu {
                Button {
                    toggle(card, \.isExpanded)
                } label: {
                    Label(card.isExpanded ? L("daralt") : L("genislet"),
                          systemImage: card.isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                Button(role: .destructive) {
                    toggle(card, \.isVisible)
                } label: {
                    Label(L("ios_hide_card"), systemImage: "eye.slash")
                }
            }
    }

    /// Market fiyatları kartı geniş hâlde üç ürün satırı gösterdiği için daha uzundur.
    private static func height(of card: DashboardCardItem) -> CGFloat {
        if card.type == .marketPrices && card.isExpanded { return 196 }
        return card.isExpanded ? 120 : 128
    }

    private func toggle(_ card: DashboardCardItem, _ keyPath: WritableKeyPath<DashboardCardItem, Bool>) {
        guard let index = store.dashboardCards.firstIndex(where: { $0.id == card.id }) else { return }
        withAnimation(.spring(duration: 0.3)) { store.dashboardCards[index][keyPath: keyPath].toggle() }
    }
}

/// Kartlarda gösterilen değerler (Android `DashboardFigures`).
struct DashboardFigures {
    let monthlyIncome: Double
    let monthlyExpense: Double
    let hasCategoryLimits: Bool
    let remainingCategoryBudget: Double
    let savingsCurrent: Double
    let savingsTarget: Double
    let upcomingPaymentsTotal: Double
    let upcomingPaymentsCount: Int
    let upcomingHorizonDays: Int
    let creditCardSpending: Double
    let accountsTotal: Double
    let accountsTotalApproximate: Bool
    let accountCount: Int
    let portfolio: PortfolioSummary
    /// Aile kartı; aile yoksa nil.
    let family: FamilyCardSummary?

    var savingsPercent: Int? {
        savingsTarget > 0 ? Int((savingsCurrent / savingsTarget * 100).rounded()) : nil
    }

    @MainActor
    init(store: FinanceStore, transactions: [TransactionItem], snapshot: MonthBudgetSnapshot) {
        let current = BudgetPeriod.current
        let monthExpenses = transactions.filter {
            $0.type == .EXPENSE && BudgetPeriod.yearMonth(of: $0.timestampMillis) == current
        }
        let limits = store.categoryLimits
        let trackedSpent = monthExpenses.filter { limits[$0.category] != nil }.reduce(0) { $0 + $1.amount }
        let upcoming = store.upcomingPayments
        let (total, approximate) = store.accountsTotal

        monthlyIncome = snapshot.income
        monthlyExpense = snapshot.totalExpense
        hasCategoryLimits = !limits.isEmpty
        remainingCategoryBudget = max(limits.values.reduce(0, +) - trackedSpent, 0)
        savingsCurrent = store.savingsCurrent
        savingsTarget = store.savingsTarget
        upcomingPaymentsTotal = upcoming.reduce(0) { $0 + $1.amount }
        upcomingPaymentsCount = upcoming.count
        upcomingHorizonDays = store.settings.storyHorizonDays
        creditCardSpending = monthExpenses.filter { $0.paymentMethod == .CREDIT_CARD }.reduce(0) { $0 + $1.amount }
        accountsTotal = total
        accountsTotalApproximate = approximate
        accountCount = store.activeAccounts.count
        portfolio = store.portfolio
        family = store.family.flatMap { FamilyCardSummary(repository: $0, rates: store.rates.rates, fallback: store.mainCurrency) }
    }
}

private struct DashboardCardView: View {
    let card: DashboardCardItem
    let figures: DashboardFigures
    let market: MarketPriceRepository
    let onAddLabel: () -> Void

    var body: some View {
        Group {
            switch card.type {
            case .budget:
                budget
            case .savings:
                compact(L("birikim"), Money.format(figures.savingsCurrent),
                        figures.savingsPercent.map { L("hedef", $0) } ?? L("hedef_belirlenmedi_2"), GFColor.green)
            case .payments:
                compact(L("odemeler"), Money.format(figures.upcomingPaymentsTotal),
                        figures.upcomingPaymentsCount > 0
                            ? L("odeme_gun_icinde", LP("payment_count", figures.upcomingPaymentsCount), LP("within_days", figures.upcomingHorizonDays))
                            : LP("gun_icinde_odeme_yok", figures.upcomingHorizonDays),
                        GFColor.orange)
            case .accounts:
                compact(L("acc_title"), accountsValue, LP("acc_count", figures.accountCount), GFColor.blue)
            case .investments:
                compact(L("inv_title"), investmentsValue, investmentsSubtitle, GFColor.gold)
            case .family:
                compact(L("fam_title"),
                        figures.family.map { Money.format($0.expense, currency: $0.currency) } ?? "—",
                        figures.family.map { "\($0.name) · " + L("fam_members_count", $0.memberCount, FamilyModels.maxMembers) }
                            ?? L("fam_card_empty"),
                        FamilyColors.accent)
            case .cards:
                compact(L("kartlarim"), Money.format(figures.creditCardSpending), L("bu_ay_kredi_kartiyla_2"), GFColor.green)
            case .limits:
                compact(L("kategori_limitleri"),
                        figures.hasCategoryLimits ? Money.format(figures.remainingCategoryBudget) : "—",
                        figures.hasCategoryLimits ? L("kalan_kategori_butcesi") : L("limit_tanimlanmadi"), GFColor.orange)
            case .goals:
                compact(L("finansal_hedefler"),
                        figures.savingsPercent.map { Money.percent($0) } ?? "—",
                        figures.savingsPercent != nil
                            ? L("birikim_hedefi", Money.format(figures.savingsTarget, showDecimals: false))
                            : L("hedef_belirlenmedi_2"),
                        GFColor.green)
            case .marketPrices:
                MarketPricesCardContent(market: market, expanded: card.isExpanded)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private var budget: some View {
        if card.isExpanded {
            VStack(spacing: 14) {
                Text(L("butce")).font(.system(size: 17, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("gelir")).font(.caption).foregroundStyle(GFColor.textSecondary)
                        Text(Money.format(figures.monthlyIncome)).font(.system(size: 16, weight: .bold)).foregroundStyle(GFColor.green)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(L("gider")).font(.caption).foregroundStyle(GFColor.textSecondary)
                        Text(Money.format(figures.monthlyExpense)).font(.system(size: 16, weight: .bold)).foregroundStyle(GFColor.red)
                    }
                }
            }
            .padding(16)
            .frame(maxHeight: .infinity)
        } else {
            VStack(alignment: .leading) {
                Text(L("butce")).font(.system(size: 15, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                Spacer()
                MiniRow(title: L("gelir"), amount: Money.format(figures.monthlyIncome), color: GFColor.green)
                MiniRow(title: L("gider"), amount: Money.format(figures.monthlyExpense), color: GFColor.red)
            }
            .padding(14)
        }
    }

    // Metinler ayrı, açık türlü özelliklerde kurulur: görünüm içindeki uzun `+` / `?:` zincirleri
    // bazı Mac'lerde "unable to type-check this expression in reasonable time" hatası verebiliyor.
    private var accountsValue: String {
        let prefix: String = figures.accountsTotalApproximate ? "≈ " : ""
        let sign: String = figures.accountsTotal < 0 ? "-" : ""
        let amount: String = Money.format(figures.accountsTotal)
        return prefix + sign + amount
    }

    private var investmentsValue: String {
        let prefix: String = figures.portfolio.approximate ? "≈ " : ""
        let amount: String = Money.format(figures.portfolio.total)
        return prefix + amount
    }

    private var investmentsSubtitle: String {
        if figures.portfolio.count > 0 { return LP("inv_count", figures.portfolio.count) }
        return L("inv_card_empty")
    }

    private func compact(_ title: String, _ value: String, _ subtitle: String, _ color: Color) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(GFColor.textPrimary).lineLimit(1)
            Spacer(minLength: 4)
            Text(value).font(.system(size: 18, weight: .heavy)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 4)
            Text(subtitle).font(.caption).foregroundStyle(GFColor.textSecondary).lineLimit(2)
        }
        .padding(14)
    }
}

/// "Ürünler" kartı (eski Market fiyatları kartı, tip kimliği aynı): sepet resmi üstünde başlık, arama kutusu görünümü
/// ve kalan tarama hakkı. Karta ya da kutuya dokununca Ürünler arama ekranı açılır (odak aramada).
/// Resim kartı kaplar (sağa hizalı); soldan sağa siyah %62 → %0 karartma, yazılar beyaz; açık ve koyu temada aynı.
private struct MarketPricesCardContent: View {
    let market: MarketPriceRepository
    let expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? 10 : 8) {
            Text(L("products_title"))
                .font(.system(size: expanded ? 17 : 15, weight: .bold))
                .foregroundStyle(Color.white)
                .lineLimit(1)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                Text(L("products_search_hint")).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: expanded ? CGFloat(260) : CGFloat.infinity, alignment: .leading)
            .background(Color.white.opacity(0.22), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.45), lineWidth: 1))
            if market.creditsLoaded, let free = market.freeScansLeft {
                // Sınırsız taramada gösterilmez.
                Text(L("scan_credits_detail", free, market.earnedScansLeft))
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(expanded ? 16 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                Image(decorative: "CardUrunlerSepet")
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .clipped()
                LinearGradient(stops: [
                    .init(color: Color.black.opacity(0.62), location: 0),
                    .init(color: Color.black.opacity(0), location: 0.65),
                ], startPoint: .leading, endPoint: .trailing)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

struct MiniRow: View {
    let title: String
    let amount: String
    let color: Color

    var body: some View {
        HStack {
            Text(title).font(.caption).foregroundStyle(GFColor.textMuted).lineLimit(1)
            Spacer(minLength: 8)
            Text(amount).font(.caption.weight(.semibold)).foregroundStyle(color)
        }
    }
}

private struct RatesWarning: View {
    let count: Int

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill").foregroundStyle(GFColor.orange)
            Text(LP("doviz_kuru_alinamadi_farkli", count)).font(.caption).foregroundStyle(GFColor.textPrimary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GFColor.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(GFColor.orange.opacity(0.4)))
    }
}

/// Günlük / haftalık / aylık harcama önerisi (sayfalı kart).
private struct SpendingSuggestionCard: View {
    let snapshot: MonthBudgetSnapshot
    @State private var page = 0

    private var pages: [(String, String, String)] {
        if snapshot.income <= 0 {
            return [
                (L("gunluk_harcama_onerisi"), "—", L("oneri_icin_bu_aya")),
                (L("haftalik_harcama_onerisi"), "—", L("oneri_icin_bu_aya")),
                (L("aylik_harcama_onerisi"), "—", L("oneri_icin_bu_aya"))
            ]
        }
        let zero = Money.format(0, showDecimals: false)
        if snapshot.safeToSpend <= 0 {
            return [
                (L("gunluk_harcama_onerisi"), L("gun_3", zero), L("bu_ayki_harcanabilir_butcen")),
                (L("haftalik_harcama_onerisi"), L("hafta", zero), L("bu_ayki_harcanabilir_butcen")),
                (L("aylik_harcama_onerisi"), L("ay", zero), L("giderler_ve_planli_odemeler"))
            ]
        }
        let weekDays = min(7, snapshot.remainingDays)
        let weekly = snapshot.dailySafeLimit * Double(weekDays)
        return [
            (L("gunluk_harcama_onerisi"), L("gun_3", Money.format(snapshot.dailySafeLimit, showDecimals: false)),
             LP("ay_sonuna_kadar_kalan", snapshot.remainingDays)),
            (L("haftalik_harcama_onerisi"), L("hafta", Money.format(weekly, showDecimals: false)),
             LP("onumuzdeki_gun_icin_harcanabilir", weekDays)),
            (L("aylik_harcama_onerisi"), L("ay", Money.format(snapshot.safeToSpend, showDecimals: false)),
             L("giderler_planli_odemeler_ve"))
        ]
    }

    var body: some View {
        let pages = self.pages
        VStack(spacing: 10) {
            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(pages[index].0).font(.caption).foregroundStyle(GFColor.textSecondary)
                        Text(pages[index].1).font(.system(size: 21, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                        Text(pages[index].2).font(.caption).foregroundStyle(GFColor.textMuted).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 78)

            HStack(spacing: 6) {
                ForEach(pages.indices, id: \.self) { index in
                    Circle()
                        .fill(page == index ? GFColor.accent : GFColor.textSecondary.opacity(0.35))
                        .frame(width: page == index ? 8 : 6, height: page == index ? 8 : 6)
                }
            }
        }
        .padding(14)
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct RecentTransactionsCard: View {
    let items: [TransactionItem]
    let store: FinanceStore
    let onSeeAll: () -> Void
    let onTap: (TransactionItem) -> Void

    var body: some View {
        GFCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L("son_islemler")).font(.system(size: 15, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                    Spacer()
                    Button(L("tumu_2"), action: onSeeAll)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(GFColor.accent)
                }
                if items.isEmpty {
                    Text(L("henuz_islem_kaydi_bulunmuyor")).font(.caption).foregroundStyle(GFColor.textSecondary)
                } else {
                    ForEach(items) { item in
                        Button {
                            onTap(store.original(of: item))
                        } label: {
                            MiniRow(title: item.type == .TRANSFER ? store.transferRoute(item) : item.title,
                                    amount: Money.signedOriginal(item), color: GFColor.amount(item.type))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// Kartları göster/gizle, genişlet ve sırala.
private struct CardManagerView: View {
    let store: FinanceStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.dashboardCards) { card in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(card.type.title).font(.body.weight(.semibold))
                            Text(card.type.description).font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                        Spacer()
                        Toggle("", isOn: binding(for: card)).labelsHidden()
                    }
                    .listRowBackground(GFColor.card)
                }
                .onMove { from, to in store.dashboardCards.move(fromOffsets: from, toOffset: to) }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(GFColor.surface)
            .navigationTitle(L("kartlari_duzenle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("tamam")) { dismiss() }
                }
            }
        }
    }

    private func binding(for card: DashboardCardItem) -> Binding<Bool> {
        Binding(
            get: { store.dashboardCards.first { $0.id == card.id }?.isVisible ?? false },
            set: { value in
                if let index = store.dashboardCards.firstIndex(where: { $0.id == card.id }) {
                    store.dashboardCards[index].isVisible = value
                }
            }
        )
    }
}

extension FinanceStore {
    /// "Ana hesap → Euro hesabı"
    func transferRoute(_ item: TransactionItem) -> String {
        let from = account(item.accountId)?.displayName ?? "?"
        let to = account(item.transferToAccountId)?.displayName ?? "?"
        return "\(from) → \(to)"
    }
}
