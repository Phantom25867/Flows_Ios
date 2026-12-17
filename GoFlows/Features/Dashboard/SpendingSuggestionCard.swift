import SwiftUI

/// Günlük / haftalık / aylık harcama önerisi (Android `SpendingSuggestionPagerCard`).
/// Her sayfada son günlerin/haftaların/dönemlerin değişken harcamaları çubuk grafik olarak, birikim
/// hedefine göre ayarlanmış öneri kesikli çizgi olarak gösterilir. Kart akan yazı gibi birkaç
/// saniyede bir sağdan sola kayar; elle kaydırma da çalışır.
struct SpendingSuggestionCard: View {
    let snapshot: MonthBudgetSnapshot
    let transactions: [TransactionItem]
    let savingsTarget: Double
    let savingsCurrent: Double

    private static let pageCount = 3
    /// Sonsuz kaydırma için sanal sayfa sayısı: hep sağdan sola akar, başa dönerken geri sarmaz.
    private static let virtualPages = pageCount * 400
    private static let autoScrollSeconds: Double = 5

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position: Int? = virtualPages / 2
    @State private var lastTouch = Date.distantPast

    private struct Page {
        let title: String
        let amount: String
        let description: String
        let bars: [SpendingBar]
        let reference: Double
        let label: (SpendingBar) -> String
    }

    private var suggestion: SpendingSuggestion {
        SpendingSuggestions.compute(
            variableExpenses: transactions
                .filter { $0.type == .EXPENSE && !$0.isRecurring }
                .map { ($0.timestampMillis, $0.amount) },
            income: snapshot.income,
            safeToSpend: snapshot.safeToSpend,
            variableExpense: snapshot.variableExpense,
            savingsAllocated: snapshot.savingsAllocated,
            remainingDays: snapshot.remainingDays,
            savingsTarget: savingsTarget,
            savingsCurrent: savingsCurrent,
            nowMillis: .nowMillis,
            periodStartOf: { BudgetPeriod.startMillis(BudgetPeriod.yearMonth(of: $0)) }
        )
    }

    private static func format(_ template: String, _ millis: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: Date(millis: millis))
    }

    private func pages(_ s: SpendingSuggestion) -> [Page] {
        let dayLabel: (SpendingBar) -> String = { $0.isCurrent ? L("bugun") : Self.format("EEE", $0.startMillis) }
        let weekLabel: (SpendingBar) -> String = { Self.format("dMMM", $0.startMillis) }
        let monthLabel: (SpendingBar) -> String = { Self.format("LLL", $0.startMillis) }
        let weekDays = min(7, snapshot.remainingDays)

        let texts: [(String, String)]
        if snapshot.income <= 0 {
            texts = Array(repeating: ("—", L("oneri_icin_bu_aya")), count: 3)
        } else if s.spendable <= 0 {
            let zero = Money.format(0, showDecimals: false)
            texts = [
                (L("gun_3", zero), L("bu_ayki_harcanabilir_butcen")),
                (L("hafta", zero), L("bu_ayki_harcanabilir_butcen")),
                (L("ay", zero), L("giderler_ve_planli_odemeler"))
            ]
        } else {
            texts = [
                (L("gun_3", Money.format(s.dailyLimit, showDecimals: false)), LP("ay_sonuna_kadar_kalan", snapshot.remainingDays)),
                (L("hafta", Money.format(s.weeklyLimit, showDecimals: false)), LP("onumuzdeki_gun_icin_harcanabilir", weekDays)),
                (L("ay", Money.format(s.spendable, showDecimals: false)), L("giderler_planli_odemeler_ve"))
            ]
        }
        return [
            Page(title: L("gunluk_harcama_onerisi"), amount: texts[0].0, description: texts[0].1,
                 bars: s.days, reference: s.dailyLimit, label: dayLabel),
            Page(title: L("haftalik_harcama_onerisi"), amount: texts[1].0, description: texts[1].1,
                 bars: s.weeks, reference: s.weekReference, label: weekLabel),
            Page(title: L("aylik_harcama_onerisi"), amount: texts[2].0, description: texts[2].1,
                 bars: s.months, reference: s.periodBudget, label: monthLabel)
        ]
    }

    /// Birikim hedefi satırı ve vurgulanıp vurgulanmayacağı; harcanabilir tutar yoksa gösterilmez.
    private func goalNote(_ s: SpendingSuggestion) -> (String, Bool)? {
        guard snapshot.income > 0, snapshot.safeToSpend > 0 else { return nil }
        switch s.goalNote {
        case .noGoal: return (L("oneri_hedef_yok"), false)
        case .goalReached: return (L("oneri_hedef_tamam"), false)
        case .alreadySaved: return (L("oneri_birikim_ayrildi"), true)
        case .reserved: return (L("oneri_birikim_payi", Money.format(s.savingsReserve, showDecimals: false)), true)
        }
    }

    var body: some View {
        let s = suggestion
        let pages = self.pages(s)
        let current = (position ?? 0) % Self.pageCount
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(0..<Self.virtualPages, id: \.self) { index in
                        pageView(pages[index % Self.pageCount])
                            .containerRelativeFrame(.horizontal)
                            .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $position)
            .simultaneousGesture(DragGesture(minimumDistance: 5).onChanged { _ in lastTouch = Date() })

            if let note = goalNote(s) {
                Text(note.0)
                    .font(.caption2)
                    .foregroundStyle(note.1 ? GFColor.accent : GFColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 6) {
                ForEach(0..<Self.pageCount, id: \.self) { index in
                    Circle()
                        .fill(current == index ? GFColor.accent : GFColor.textSecondary.opacity(0.35))
                        .frame(width: current == index ? 8 : 6, height: current == index ? 8 : 6)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(14)
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        // Akan yazı gibi: kullanıcı yakın zamanda kaydırmadıysa kart birkaç saniyede bir sola kayar.
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.autoScrollSeconds))
                if Task.isCancelled { break }
                guard Date().timeIntervalSince(lastTouch) >= Self.autoScrollSeconds else { continue }
                withAnimation(.easeInOut(duration: 0.9)) {
                    position = min((position ?? Self.virtualPages / 2) + 1, Self.virtualPages - 1)
                }
            }
        }
    }

    private func pageView(_ page: Page) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(page.title).font(.caption).foregroundStyle(GFColor.textSecondary)
            Text(page.amount).font(.system(size: 21, weight: .bold)).foregroundStyle(GFColor.textPrimary)
            Text(page.description).font(.caption).foregroundStyle(GFColor.textMuted).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
            SpendingBarChart(bars: page.bars, reference: page.reference, label: page.label)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Çubuklar harcananı, kesikli çizgi birikim hedefine göre önerilen limiti gösterir. Öneriyi aşan
/// çubuk kırmızıdır; içinde bulunulan gün/hafta/dönem tam renkte, öncekiler soluk çizilir.
private struct SpendingBarChart: View {
    let bars: [SpendingBar]
    let reference: Double
    let label: (SpendingBar) -> String

    private var maxValue: Double {
        let m = max(bars.map(\.spent).max() ?? 0, reference)
        return m <= 0 ? 1 : m * 1.1
    }

    private func color(_ bar: SpendingBar) -> Color {
        if reference <= 0 { return GFColor.textSecondary }
        return bar.spent > reference ? GFColor.red : GFColor.accent
    }

    var body: some View {
        let maxValue = self.maxValue
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(bars.indices, id: \.self) { i in
                        let bar = bars[i]
                        GeometryReader { geo in
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 6).fill(GFColor.textSecondary.opacity(0.12))
                                if bar.spent > 0 {
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(color(bar).opacity(bar.isCurrent ? 1 : 0.55))
                                        .frame(height: max(geo.size.height * min(bar.spent / maxValue, 1), 3))
                                }
                            }
                        }
                    }
                }
                if reference > 0 {
                    GeometryReader { geo in
                        let y = geo.size.height * (1 - min(reference / maxValue, 1))
                        Path { p in
                            p.move(to: CGPoint(x: 0, y: y))
                            p.addLine(to: CGPoint(x: geo.size.width, y: y))
                        }
                        .stroke(GFColor.textPrimary.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    }
                }
            }
            .frame(height: 64)

            HStack(spacing: 8) {
                ForEach(bars.indices, id: \.self) { i in
                    let bar = bars[i]
                    Text(label(bar))
                        .font(.system(size: 10, weight: bar.isCurrent ? .semibold : .regular))
                        .foregroundStyle(bar.isCurrent ? GFColor.textPrimary : GFColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                }
            }

            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(reference > 0 ? GFColor.accent : GFColor.textSecondary)
                    .frame(width: 8, height: 8)
                Text(L("oneri_harcanan")).font(.system(size: 10)).foregroundStyle(GFColor.textSecondary)
                if reference > 0 {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: 1))
                        p.addLine(to: CGPoint(x: 14, y: 1))
                    }
                    .stroke(GFColor.textPrimary.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [3, 2]))
                    .frame(width: 14, height: 2)
                    .padding(.leading, 8)
                    Text("\(L("oneri_cizgisi")) \(Money.format(reference, showDecimals: false))")
                        .font(.system(size: 10))
                        .foregroundStyle(GFColor.textSecondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard let current = bars.last else { return "" }
        return L("oneri_grafik_aciklama", label(current),
                 Money.format(current.spent, showDecimals: false),
                 Money.format(reference, showDecimals: false))
    }
}
