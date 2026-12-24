import SwiftUI
import UIKit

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
    /// Kart düzenleme sayfası; üst çubuktaki simgeyle açılır (Android `GoFlowsTopBar`). Sıralama orada da
    /// sürükleyerek yapılabilir.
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
    /// Son yer değiştirilen kart: parmak onun yuvasından çıkana kadar onunla yeniden yer değiştirilmez.
    @State private var lastSwappedId: String?
    @State private var gridWidth: CGFloat = 0
    /// Son uzun basmanın bittiği an; parmak kalkınca gelen dokunma kartı açmasın diye.
    @State private var lastHoldEnd: Date = .distantPast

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
        .coordinateSpace(name: Self.scrollSpace)
        .scrollDisabled(draggingId != nil)
        .background(GFColor.background.ignoresSafeArea())
        .sensoryFeedback(.impact(weight: .medium), trigger: draggingId) { _, new in new != nil }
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

    /// Kartlar tek bir ForEach'te durur (satır başına HStack yok): sürüklenen kart başka satıra geçince
    /// kimliği değişmez, böylece süren uzun basma hareketi kesilmez. Diziliş `DashboardGridLayout`'ta.
    private func cardRows(_ cards: [DashboardCardItem], figures: DashboardFigures) -> some View {
        DashboardGridLayout {
            ForEach(cards) { item in
                card(item, figures: figures)
                    .layoutValue(key: CardExpandedKey.self, value: item.isExpanded)
                    .layoutValue(key: CardDragOriginKey.self, value: dragOrigin(for: item))
            }
        }
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(CardFramesKey.self) { cardFrames = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
    }

    /// Kart çerçevelerinin ve parmak konumunun ortak koordinat alanı.
    static let cardSpace = "dashboardCards"
    private static var space: String { cardSpace }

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
                    RoundedRectangle(cornerRadius: 20, style: .continuous).fill(GFColor.cardActive.opacity(0.35))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(GFColor.accent, lineWidth: 2)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if isSelected || isDragging {
                    removeBadge(card)
                }
            }
            .overlay {
                if isSelected && draggingId == nil {
                    // Android `EditSizePopup`: düğme kartın üstüne konur; görünen alanın tepesinde yer yoksa
                    // (ör. ilk satırda üst çubuğun altına kaçacaksa) kartın altına.
                    GeometryReader { proxy in
                        let roomAbove = proxy.frame(in: .named(Self.scrollSpace)).minY >= Self.sizeButtonRoom
                        sizeButton(card)
                            .position(x: proxy.size.width / 2,
                                      y: roomAbove ? -Self.sizeButtonRoom / 2 : proxy.size.height + Self.sizeButtonRoom / 2)
                    }
                }
            }
            .scaleEffect(isDragging ? 1.03 : (isSelected ? 0.9 : 1))
            .shadow(color: .black.opacity(isDragging ? 0.3 : (isSelected ? 0.15 : 0)), radius: isDragging ? 16 : 8, y: 4)
            // Seçili ya da sürüklenen kart diğerlerinin önünde çizilir.
            .zIndex(isDragging ? 10 : (isSelected ? 5 : 0))
            .animation(.spring(duration: 0.25), value: isSelected)
            .animation(.spring(duration: 0.2), value: isDragging)
            .onTapGesture {
                // Uzun basıp bırakınca gelen dokunma yok sayılır (seçim kalsın, kart açılmasın).
                guard draggingId == nil, Date().timeIntervalSince(lastHoldEnd) > 0.3 else { return }
                // Android f5e50bc: düzenleme modunda herhangi bir karta (seçili kart ve bütçe kartı dahil) dokunmak
                // modu kapatır, kartın ekranını açmaz. Kaldır ve Büyüt/Küçült ayrı dokunma alanlarıdır.
                if selectedId == nil {
                    // Ürünler kartı henüz etkin değil ("Yakında"): dokununca bir şey açılmaz.
                    guard card.type != .marketPrices else { return }
                    onOpenCard(card.type)
                } else {
                    clearSelection()
                }
            }
            .modifier(CardEditGesture(
                onBegan: { startDrag(card, at: $0) },
                onChanged: { location in
                    guard draggingId == card.id else { return }
                    fingerLocation = location
                    dragMoved(card)
                },
                onEnded: { finishDrag() },
                menu: { cardMenu(card) }
            ))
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
    }

    /// Büyüt/Küçült düğmesinin kart dışında kapladığı yükseklik (düğme ~32 + 8 boşluk + pay).
    private static let sizeButtonRoom: CGFloat = 44
    /// Kaydırma alanının görünen çerçevesi; kartın ekrandaki yerini (üst boşluğu) ölçmek için.
    private static let scrollSpace = "dashboardScroll"

    /// Uzun basma tamamlandı (Android `onDragStart`): kart seçilir, sürükleme başlar.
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

    /// Sürüklenen kartın sol üst köşesi: parmağın altında kalır, yuvasından bağımsızdır.
    ///
    /// Eskiden kart kendi yuvasına göre `.offset` ile kaydırılıyordu. Yer değiştirmede yuva yaylı
    /// animasyonla kayarken ofset bir sonraki karede (GeometryReader gecikmesiyle) ve animasyonsuz
    /// düzeltiliyordu; kart önce yeni yuva kadar sıçrıyor, sonra geri geliyordu (yukarı-aşağı titreme).
    /// Artık kartı doğrudan ızgara yerleşimi parmağın altına koyar; yer değiştirmede konumu hiç değişmez.
    /// Android'de de sürüklenen kartta `animateItem` kapalıdır.
    private func dragOrigin(for card: DashboardCardItem) -> CGPoint? {
        guard draggingId == card.id, grabOffset != .zero else { return nil }
        return CGPoint(x: fingerLocation.x - grabOffset.width, y: fingerLocation.y - grabOffset.height)
    }

    private func dragMoved(_ card: DashboardCardItem) {
        let visible = store.dashboardCards.filter(\.isVisible)
        // İsabet, kartların ekranda animasyonla kayan çerçevelerine değil, sıranın hedef yuvalarına bakar
        // (Android `slotOf`: LazyGrid'in yerleşim yuvası). Eskiden yer değiştiren kart eski yuvasına kayarken
        // parmağın altından geçiyor, bu kez onunla geri yer değiştiriliyordu; kartlar ileri geri titriyordu.
        let slots = Self.slots(of: visible, width: gridWidth)
        let slotOf: (DashboardCardItem) -> CGRect? = { item in
            // Izgara genişliği henüz ölçülmediyse `slots` boştur; dizin taşmasın diye kartın çerçevesine düşülür.
            visible.firstIndex(where: { $0.id == item.id }).flatMap { slots.indices.contains($0) ? slots[$0] : nil }
                ?? cardFrames[item.id]
        }
        if let last = lastSwappedId, let lastCard = visible.first(where: { $0.id == last }),
           slotOf(lastCard)?.contains(fingerLocation) != true {
            lastSwappedId = nil
        }
        let hit = visible.first { $0.id != card.id && $0.id != lastSwappedId && slotOf($0)?.contains(fingerLocation) == true }
        dropTargetId = hit?.id
        guard let hit, Date().timeIntervalSince(lastSwap) > 0.16,
              let from = visible.firstIndex(where: { $0.id == card.id }),
              let to = visible.firstIndex(where: { $0.id == hit.id }) else { return }
        let moved = DashboardCardOrder.move(visible, from: from, to: to, isExpanded: { $0.isExpanded })
        let updated = DashboardCardOrder.fillGaps(moved, isExpanded: { $0.isExpanded })
        guard updated.map(\.id) != visible.map(\.id) else { return }
        lastSwap = Date()
        lastSwappedId = hit.id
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
        lastSwappedId = nil
    }

    private func clearSelection() {
        guard selectedId != nil || draggingId != nil else { return }
        selectedId = nil
        draggingId = nil
        dropTargetId = nil
        grabOffset = .zero
    }

    /// iOS 17 yedeği: kendi uzun basma hareketimiz yok, basılı tutunca sistem menüsü açılır.
    @ViewBuilder
    private func cardMenu(_ card: DashboardCardItem) -> some View {
        Button {
            toggle(card, \.isExpanded)
        } label: {
            Label(card.isExpanded ? L("kucult") : L("buyut"),
                  systemImage: card.isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        }
        Button {
            showCardManager = true
        } label: {
            Label(L("kartlari_duzenle"), systemImage: "square.grid.2x2")
        }
        Button(role: .destructive) {
            toggle(card, \.isVisible)
        } label: {
            Label(L("ios_hide_card"), systemImage: "eye.slash")
        }
    }

    /// Kartların verilen sıradaki hedef yuvaları (ızgara yerleşimiyle aynı hesap; genişlik yoksa boş).
    private static func slots(of cards: [DashboardCardItem], width: CGFloat) -> [CGRect] {
        guard width > 0 else { return [] }
        return DashboardGridLayout.frames(width: width, count: cards.count,
                                          isExpanded: { cards[$0].isExpanded },
                                          height: { index, _ in height(of: cards[index]) }).frames
    }

    /// Kart yükseklikleri Android `DashboardCardItem` ile aynı (b379dab): geniş 142, dar 120. Bütçe kartı daha
    /// uzundur (geniş 172: başlık, net akış, gelir/gider; dar 136: dört satır). Ürünler kartı "Yakında" olduğu
    /// için ürün satırı göstermez, özel yüksekliği yoktur.
    private static func height(of card: DashboardCardItem) -> CGFloat {
        if card.type == .budget { return card.isExpanded ? 172 : 136 }
        return card.isExpanded ? 142 : 120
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

private struct CardExpandedKey: LayoutValueKey {
    static let defaultValue = false
}

/// Sürüklenen kartın ızgaradaki sol üst köşesi; nil ise kart kendi yuvasında durur.
private struct CardDragOriginKey: LayoutValueKey {
    static let defaultValue: CGPoint? = nil
}

/// Genel Bakış kart ızgarası (Android `LazyVerticalGrid`, 2 sütun): geniş kart tek başına bir satır,
/// dar kartlar ikişer ikişer; tek kalan dar kart solda durur.
private struct DashboardGridLayout: Layout {
    var horizontalSpacing: CGFloat = 12
    var verticalSpacing: CGFloat = 14

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        return CGSize(width: width, height: frames(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = frames(width: bounds.width, subviews: subviews)
        for index in subviews.indices {
            let frame = result.frames[index]
            // Sürüklenen kart yuvasını boş bırakır ve parmağın altına yerleşir (geniş kart yalnızca dikeyde).
            var origin = frame.origin
            if let drag = subviews[index][CardDragOriginKey.self] {
                origin = CGPoint(x: subviews[index][CardExpandedKey.self] ? frame.minX : drag.x, y: drag.y)
            }
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                                  proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        Self.frames(width: width, count: subviews.count, horizontalSpacing: horizontalSpacing,
                    verticalSpacing: verticalSpacing,
                    isExpanded: { subviews[$0][CardExpandedKey.self] },
                    height: { subviews[$0].sizeThatFits(ProposedViewSize(width: $1, height: nil)).height })
    }

    /// Yuvaların hesabı; sürükleme isabeti de aynı hesabı kullanır.
    static func frames(width: CGFloat, count: Int, horizontalSpacing: CGFloat = 12, verticalSpacing: CGFloat = 14,
                       isExpanded: (Int) -> Bool,
                       height: (Int, CGFloat) -> CGFloat) -> (frames: [CGRect], height: CGFloat) {
        let half = max(0, (width - horizontalSpacing) / 2)
        var frames = Array(repeating: CGRect.zero, count: count)
        var y: CGFloat = 0
        var pending: Int?

        func flushPending() {
            guard let p = pending else { return }
            let h = height(p, half)
            frames[p] = CGRect(x: 0, y: y, width: half, height: h)
            y += h + verticalSpacing
            pending = nil
        }

        for index in 0..<count {
            if isExpanded(index) {
                flushPending()
                let h = height(index, width)
                frames[index] = CGRect(x: 0, y: y, width: width, height: h)
                y += h + verticalSpacing
            } else if let p = pending {
                let h = max(height(p, half), height(index, half))
                frames[p] = CGRect(x: 0, y: y, width: half, height: h)
                frames[index] = CGRect(x: half + horizontalSpacing, y: y, width: half, height: h)
                y += h + verticalSpacing
                pending = nil
            } else {
                pending = index
            }
        }
        flushPending()
        return (frames, max(0, y - verticalSpacing))
    }
}

/// Kartı uzun basıp sürükleme (Android `detectDragGesturesAfterLongPress`).
///
/// Android'de parmak basılı tutma süresi dolmadan dokunma eşiğini aşarsa hareket düşer ve liste kayar;
/// süre dolunca kart seçilir ve sonraki hareketler kartı taşır. SwiftUI'nin kendi `LongPressGesture` /
/// `DragGesture` hareketleri ScrollView içinde kartın üstündeki kaydırmayı yutuyordu. iOS 18'de aynı davranış
/// UIKit'in `UILongPressGestureRecognizer`'ıyla kurulur: ScrollView'ın kaydırma tanıyıcısıyla doğal olarak
/// yarışır, parmak 10 pt kayarsa düşer ve kaydırma kazanır. iOS 17'de yerine sistemin bağlam menüsü açılır.
private struct CardEditGesture<Menu: View>: ViewModifier {
    let onBegan: (CGPoint) -> Void
    let onChanged: (CGPoint) -> Void
    let onEnded: () -> Void
    @ViewBuilder let menu: () -> Menu

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(HoldToDragRecognizer(onBegan: onBegan, onChanged: onChanged, onEnded: onEnded))
        } else {
            content.contextMenu { menu() }
        }
    }
}

@available(iOS 18.0, *)
private struct HoldToDragRecognizer: UIGestureRecognizerRepresentable {
    /// Android `longPressTimeout` (400 ms) ve dokunma eşiği (~8 dp) karşılığı.
    static let holdDuration: TimeInterval = 0.4
    static let allowableMovement: CGFloat = 10

    let onBegan: (CGPoint) -> Void
    let onChanged: (CGPoint) -> Void
    let onEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = Self.holdDuration
        recognizer.allowableMovement = Self.allowableMovement
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let location = context.converter.location(in: .named(DashboardView.cardSpace))
        switch recognizer.state {
        case .began: onBegan(location)
        case .changed: onChanged(location)
        case .ended, .cancelled, .failed: onEnded()
        default: break
        }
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
        // Kendi kategorilerin harcaması "Diğer" limitine sayılmaz (Android `DashboardScreen`, Bütçe ekranıyla aynı).
        let trackedSpent = monthExpenses.filter { !$0.isCustomCategory && limits[$0.category] != nil }.reduce(0) { $0 + $1.amount }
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
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private var budget: some View {
        // Net akış: bu ayın geliri eksi gideri (Android `BudgetCardContent`).
        let net = figures.monthlyIncome - figures.monthlyExpense
        let netColor = net < 0 ? GFColor.red : GFColor.green
        let netText = formatSignedBalance(net, currency: figures.mainCurrency)
        let availableColor = figures.availableToSpend < 0 ? GFColor.red : GFColor.textPrimary
        let availableText = formatSignedBalance(figures.availableToSpend, currency: figures.mainCurrency)
        // Geniş kartta "Kullanılabilir" satırı yok (Android b379dab); dar kart dört satırıyla kalır.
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
        // Android gibi `formatSignedBalance`: "Bakiyeleri gizle" açıkken eksi işareti de gizlenir ("-•••••" olmaz).
        let amount: String = formatSignedBalance(figures.accountsTotal, currency: figures.mainCurrency)
        return prefix + amount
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
/// ve kalan tarama hakkı. Özellik henüz etkin değil: kart soluk çizilir, üstünde "Yakında" yazar ve dokununca
/// bir şey açılmaz (dokunma `DashboardView` içinde yok sayılır; düzenleme hareketleri çalışır).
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
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .saturation(0.35)
        .opacity(0.45)
        .overlay {
            Text(L("products_coming_soon"))
                .font(.system(size: expanded ? 15 : 13, weight: .bold))
                .foregroundStyle(GFColor.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(GFColor.card, in: Capsule())
                .overlay(Capsule().stroke(GFColor.divider, lineWidth: 1))
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("products_title") + ", " + L("products_coming_soon"))
        .accessibilityAddTraits(.isStaticText)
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
                            MiniRow(title: item.type == .TRANSFER ? store.transferRoute(item) : store.displayTitle(item),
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
                Section {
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
                } header: {
                    // Android `CardManagerSheetContent` açıklaması.
                    Text(L("gorunmesini_istedigin_kartlari"))
                        .font(.footnote)
                        .foregroundStyle(GFColor.textSecondary)
                        .textCase(nil)
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(GFColor.surface)
            .navigationTitle(L("ana_ekran_kartlarini_yonet"))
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
