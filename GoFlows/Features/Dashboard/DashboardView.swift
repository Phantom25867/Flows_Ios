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
    /// Kart düzenleme sayfası; üst çubuktaki simgeyle açılır (Android `GoFlowsTopBar`).
    @Binding var showCardManager: Bool

    // Uzun basıp sürükleyerek sıralama (Android `GenelBakisContent`): seçili kartta kaldırma rozeti ve
    // Büyüt/Küçült düğmesi çıkar; sürüklenen kart parmağı izler, üstüne geldiği kartla yer değiştirir.
    @State private var selectedId: String?
    @State private var draggingId: String?
    @State private var dropTargetId: String?
    @State private var cardFrames: [String: CGRect] = [:]
    @State private var grabOffset: CGSize = .zero
    @State private var fingerLocation: CGPoint = .zero
    @State private var lastSwap: Date = .distantPast
    /// Son uzun basmanın bittiği an; parmak kalkınca gelen dokunma kartı açmasın diye.
    @State private var lastHoldEnd: Date = .distantPast
    @GestureState private var gestureActive = false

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

                SpendingSuggestionCard(snapshot: snapshot, transactions: display,
                                       savingsTarget: store.savingsTarget, savingsCurrent: store.savingsCurrent)

                cardRows(visible, figures: figures)
                    .zIndex(1)

                RecentTransactionsCard(
                    items: Array(display.sorted { $0.timestampMillis > $1.timestampMillis }.prefix(3)),
                    store: store,
                    onSeeAll: onSeeAll,
                    onTap: onEdit
                )

                Color.clear.frame(height: 24)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            // Boş alana dokununca seçim kalkar.
            .background(Color.clear.contentShape(Rectangle()).onTapGesture { clearSelection() })
        }
        .scrollDisabled(draggingId != nil)
        .background(GFColor.background.ignoresSafeArea())
        .sensoryFeedback(.impact(weight: .medium), trigger: draggingId) { _, new in new != nil }
        .onChange(of: gestureActive) { _, active in
            // Sürükleme sistemce kesilirse (onEnded gelmeyebilir) sürükleme durumu temizlenir; sıra korunur.
            if !active && draggingId != nil { finishDrag() }
        }
        .onChange(of: visible.map(\.id)) { _, ids in
            if let selectedId, !ids.contains(selectedId) { clearSelection() }
        }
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
                // Seçili ya da sürüklenen kartın satırı, üstündeki satırların önünde çizilir.
                .zIndex(row.contains { $0.id == draggingId || $0.id == selectedId } ? 2 : 0)
            }
        }
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(CardFramesKey.self) { cardFrames = $0 }
    }

    private static let space = "dashboardCards"
    /// Düzenleme modunu açan basılı tutma süresi (iOS'un bağlam menüsü gibi yarım saniye).
    private static let holdDuration: Double = 0.5

    private func card(_ card: DashboardCardItem, figures: DashboardFigures) -> some View {
        let isSelected = selectedId == card.id
        let isDragging = draggingId == card.id
        let isDropTarget = dropTargetId == card.id
        return DashboardCardView(card: card, figures: figures, market: store.marketPrices, onAddLabel: onAddLabel)
            .frame(height: Self.height(of: card))
            .background(GeometryReader { proxy in
                Color.clear.preference(key: CardFramesKey.self, value: [card.id: proxy.frame(in: .named(Self.space))])
            })
            .overlay {
                if isSelected || isDragging {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(GFColor.cardActive.opacity(0.35))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(GFColor.accent, lineWidth: 2)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if isSelected || isDragging {
                    removeBadge(card)
                }
            }
            .overlay(alignment: .top) {
                if isSelected && draggingId == nil {
                    sizeButton(card)
                }
            }
            .scaleEffect(isDragging ? 1.03 : (isSelected ? 0.9 : 1))
            .shadow(color: .black.opacity(isDragging ? 0.3 : (isSelected ? 0.15 : 0)), radius: isDragging ? 16 : 8, y: 4)
            .offset(isDragging ? dragOffset(for: card) : .zero)
            .zIndex(isDragging ? 10 : 0)
            .animation(.spring(duration: 0.25), value: isSelected)
            .animation(.spring(duration: 0.2), value: isDragging)
            .onTapGesture {
                // Uzun basıp bırakınca gelen dokunma yok sayılır (seçim kalsın, kart açılmasın).
                guard draggingId == nil, Date().timeIntervalSince(lastHoldEnd) > 0.3 else { return }
                // Android: seçim varken dokunmak kartı açmaz, seçimi kaldırır (bütçe kartı hariç).
                if selectedId == nil || card.type == .budget {
                    clearSelection()
                    onOpenCard(card.type)
                } else {
                    clearSelection()
                }
            }
            // `.gesture` ScrollView içinde kaydırmayı yutuyordu (iOS 18+ hareketler UIKit tanıyıcısıdır).
            // Eşzamanlı hareket kaydırmayı ScrollView'a bırakır: parmak 10 pt kayarsa uzun basma düşer ve
            // liste kayar; yarım saniye kıpırdamadan basılı tutulursa `scrollDisabled` kaydırmayı kapatır.
            .simultaneousGesture(dragGesture(for: card))
            .accessibilityAction(named: card.isExpanded ? L("kucult") : L("buyut")) { toggle(card, \.isExpanded) }
            .accessibilityAction(named: L("ios_hide_card")) { toggle(card, \.isVisible) }
    }

    /// Seçili kartın sağ üstündeki kaldırma rozeti (Android: kırmızı eksi, kart gizlenir).
    private func removeBadge(_ card: DashboardCardItem) -> some View {
        Button {
            clearSelection()
            toggle(card, \.isVisible)
        } label: {
            Capsule().fill(GFColor.red).frame(width: 12, height: 2.5)
                .frame(width: 26, height: 26)
                .background(GFColor.card, in: Circle())
                .overlay(Circle().stroke(GFColor.divider, lineWidth: 1))
                .shadow(color: .black.opacity(0.2), radius: 4)
        }
        .buttonStyle(.plain)
        .offset(x: 6, y: -6)
        .accessibilityLabel(L("ios_hide_card"))
    }

    /// Seçili kartın üstündeki Büyüt / Küçült düğmesi (Android `EditSizePopup`).
    private func sizeButton(_ card: DashboardCardItem) -> some View {
        Button {
            clearSelection()
            toggle(card, \.isExpanded)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: card.isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 13, weight: .bold))
                Text(card.isExpanded ? L("kucult") : L("buyut"))
                    .font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(GFColor.onAccent)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(GFColor.accent, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .offset(y: -44)
    }

    /// Uzun bas (0,5 sn, parmak 10 pt'den fazla kaymadan) ve sürükle. Geniş kart yalnızca dikeyde hareket eder.
    ///
    /// Dikkat: `.first(true)` parmak ekrana değer değmez gelir (basma sürüyor demektir, uzun basma tamamlanmadı).
    /// Seçim orada başlatılırsa her kaydırma denemesi düzenleme modunu açar ve kaydırmayı kilitler.
    /// Uzun basma yalnızca `.second` geldiğinde tamamlanmıştır.
    private func dragGesture(for card: DashboardCardItem) -> some Gesture {
        LongPressGesture(minimumDuration: Self.holdDuration, maximumDistance: 10)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space)))
            .updating($gestureActive) { value, state, _ in
                if case .second(_, _) = value { state = true }
            }
            .onChanged { value in
                switch value {
                case .second(true, nil):
                    // Uzun basma tamamlandı, parmak henüz kıpırdamadı: kart seçilir, sürükleme başlar.
                    if draggingId != card.id { startDrag(card, at: nil) }
                case .second(true, let drag?):
                    if draggingId != card.id { startDrag(card, at: drag.startLocation) }
                    if grabOffset == .zero, let frame = cardFrames[card.id] {
                        grabOffset = CGSize(width: drag.startLocation.x - frame.minX, height: drag.startLocation.y - frame.minY)
                    }
                    fingerLocation = drag.location
                    dragMoved(card)
                default:
                    break
                }
            }
            .onEnded { _ in finishDrag() }
    }

    private func startDrag(_ card: DashboardCardItem, at location: CGPoint?) {
        selectedId = card.id
        draggingId = card.id
        dropTargetId = nil
        if let location, let frame = cardFrames[card.id] {
            grabOffset = CGSize(width: location.x - frame.minX, height: location.y - frame.minY)
            fingerLocation = location
        } else {
            grabOffset = .zero
        }
    }

    /// Sürüklenen kart, parmağın altında kalacak şekilde kendi (değişen) yuvasına göre kaydırılır.
    private func dragOffset(for card: DashboardCardItem) -> CGSize {
        guard grabOffset != .zero, let frame = cardFrames[card.id] else { return .zero }
        let x = fingerLocation.x - grabOffset.width - frame.minX
        let y = fingerLocation.y - grabOffset.height - frame.minY
        return CGSize(width: card.isExpanded ? 0 : x, height: y)
    }

    private func dragMoved(_ card: DashboardCardItem) {
        let visible = store.dashboardCards.filter(\.isVisible)
        let hit = visible.first { $0.id != card.id && cardFrames[$0.id]?.contains(fingerLocation) == true }
        dropTargetId = hit?.id
        guard let hit, Date().timeIntervalSince(lastSwap) > 0.16,
              let from = visible.firstIndex(where: { $0.id == card.id }),
              let to = visible.firstIndex(where: { $0.id == hit.id }) else { return }
        let moved = DashboardCardOrder.move(visible, from: from, to: to, isExpanded: { $0.isExpanded })
        let updated = DashboardCardOrder.fillGaps(moved, isExpanded: { $0.isExpanded })
        guard updated.map(\.id) != visible.map(\.id) else { return }
        lastSwap = Date()
        dropTargetId = nil
        // Android `setVisibleCardsOrder`: görünenler yeni sırada, gizliler sonda.
        withAnimation(.spring(duration: 0.3)) {
            store.dashboardCards = updated + store.dashboardCards.filter { !$0.isVisible }
        }
    }

    private func finishDrag() {
        lastHoldEnd = Date()
        withAnimation(.spring(duration: 0.25)) {
            draggingId = nil
            dropTargetId = nil
            grabOffset = .zero
        }
    }

    private func clearSelection() {
        guard selectedId != nil || draggingId != nil else { return }
        selectedId = nil
        draggingId = nil
        dropTargetId = nil
        grabOffset = .zero
    }

    /// Market fiyatları kartı geniş hâlde üç ürün satırı gösterdiği için daha uzundur.
    private static func height(of card: DashboardCardItem) -> CGFloat {
        if card.type == .marketPrices && card.isExpanded { return 196 }
        // Geniş bütçe kartı net akış ve kullanılabilir tutar için daha uzundur (Android 186 dp).
        if card.type == .budget && card.isExpanded { return 186 }
        return card.isExpanded ? 120 : 128
    }

    private func toggle(_ card: DashboardCardItem, _ keyPath: WritableKeyPath<DashboardCardItem, Bool>) {
        guard let index = store.dashboardCards.firstIndex(where: { $0.id == card.id }) else { return }
        withAnimation(.spring(duration: 0.3)) { store.dashboardCards[index][keyPath: keyPath].toggle() }
    }
}

/// Kartların Genel Bakış içindeki çerçeveleri (sürükleme isabeti için).
private struct CardFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Kartlarda gösterilen değerler (Android `DashboardFigures`).
struct DashboardFigures {
    let monthlyIncome: Double
    let monthlyExpense: Double
    /// Gelir − giderler − ödenmemiş tekrarlayan ödemeler − bu ayki birikim (Bütçe ekranındaki harcanabilir tutar).
    let availableToSpend: Double
    let mainCurrency: AppCurrency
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
        availableToSpend = snapshot.safeToSpend
        mainCurrency = store.mainCurrency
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
        // Net akış: bu ayın geliri eksi gideri (Android `BudgetCardContent`).
        let net = figures.monthlyIncome - figures.monthlyExpense
        let netColor = net < 0 ? GFColor.red : GFColor.green
        let netText = formatSignedBalance(net, currency: figures.mainCurrency)
        let availableColor = figures.availableToSpend < 0 ? GFColor.red : GFColor.textPrimary
        let availableText = formatSignedBalance(figures.availableToSpend, currency: figures.mainCurrency)
        if card.isExpanded {
            VStack(spacing: 8) {
                Text(L("butce")).font(.system(size: 17, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                VStack(spacing: 0) {
                    Text(L("net_akis")).font(.caption).foregroundStyle(GFColor.textSecondary)
                    Text(netText).font(.system(size: 22, weight: .heavy)).foregroundStyle(netColor)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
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
                HStack(spacing: 6) {
                    Text(L("kullanilabilir")).font(.caption).foregroundStyle(GFColor.textSecondary)
                    Text(availableText).font(.system(size: 13, weight: .semibold)).foregroundStyle(availableColor).lineLimit(1)
                }
            }
            .padding(16)
            .frame(maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("butce")).font(.system(size: 15, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                Spacer(minLength: 2)
                MiniRow(title: L("net_akis"), amount: netText, color: netColor)
                MiniRow(title: L("gelir"), amount: Money.format(figures.monthlyIncome), color: GFColor.green)
                MiniRow(title: L("gider"), amount: Money.format(figures.monthlyExpense), color: GFColor.red)
                MiniRow(title: L("kullanilabilir"), amount: availableText, color: availableColor)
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
