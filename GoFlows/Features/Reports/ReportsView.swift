import SwiftUI

/// Raporlar (Android `RaporlarContent`): KPI'lar, 6 aylık nakit akışı, kategori dağılımı,
/// ödeme yöntemi kırılımı ve özet içgörüler. Transferler gelir/gider sayılmaz.
struct ReportsView: View {
    let store: FinanceStore

    enum Scope: CaseIterable {
        case monthly, sixMonths

        var label: String { self == .monthly ? L("aylik_gorunum") : L("son_6_ay_trend") }
    }

    @State private var period = BudgetPeriod.current
    @State private var scope: Scope = .monthly
    @State private var breakdownType: TransactionType = .EXPENSE
    @State private var highlighted: ReportCategory?

    var body: some View {
        let display = store.displayTransactions
        let report = MonthReport(transactions: display, period: period) { item in
            // Özel kategoriler raporda kendi adıyla görünür (Android `categoryDisplayOf`).
            let shown = store.categoryDisplay(for: item)
            let id = store.customCategory(item.categoryId) != nil ? item.categoryId : item.category.id
            return ReportCategory(id: id, label: shown.label, symbol: shown.symbol, color: shown.color)
        }

        ScrollView {
            VStack(spacing: 14) {
                MonthNavigator(period: $period)
                    .onChange(of: period) { _, _ in highlighted = nil }

                scopeSwitcher

                kpis(report)

                if scope == .sixMonths {
                    SixMonthChart(points: report.trend)
                }

                CategoryBreakdownCard(
                    type: $breakdownType,
                    entries: breakdownType == .EXPENSE ? report.expenseByCategory : report.incomeByCategory,
                    highlighted: $highlighted
                )

                PaymentMethodCard(total: report.expense, items: report.paymentBreakdown)

                InsightsCard(report: report)
                    .padding(.bottom, 90)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
        .background(GFColor.background.ignoresSafeArea())
        .onChange(of: store.settings.budgetStartDay) { _, _ in period = BudgetPeriod.current }
    }

    private var scopeSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(Scope.allCases, id: \.self) { option in
                let selected = scope == option
                Button { withAnimation(.easeInOut(duration: 0.2)) { scope = option } } label: {
                    Text(option.label)
                        .font(.system(size: 12, weight: selected ? .bold : .medium))
                        .foregroundStyle(selected ? GFColor.textPrimary : GFColor.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(selected ? GFColor.cardActive : Color.clear, in: RoundedRectangle(cornerRadius: 11))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(GFColor.divider))
    }

    private func kpis(_ report: MonthReport) -> some View {
        let rate: Int? = report.income > 0 ? Int((report.net / report.income * 100).rounded()) : nil
        let rateColor: Color = {
            guard let rate else { return GFColor.textSecondary }
            return rate >= 20 ? GFColor.green : (rate >= 0 ? GFColor.blue : GFColor.red)
        }()
        return HStack(spacing: 10) {
            KpiTile(title: L("net_akis"), value: Money.net(report.net), accent: report.net >= 0 ? GFColor.green : GFColor.red)
            KpiTile(title: L("tasarruf_orani"), value: rate.map(Money.percent) ?? "—", accent: rateColor)
            KpiTile(title: L("islem_adedi"), value: "\(report.count)", accent: GFColor.orange)
        }
    }
}

/// Raporda bir kategori satırı: yerleşik kategori ya da kullanıcının özel kategorisi.
struct ReportCategory: Hashable {
    let id: String
    let label: String
    let symbol: String
    let color: Color

    init(id: String, label: String, symbol: String, color: Color) {
        self.id = id
        self.label = label
        self.symbol = symbol
        self.color = color
    }

    init(_ category: TransactionCategory) {
        self.init(id: category.id, label: category.label, symbol: category.symbol, color: category.color)
    }

    static func == (lhs: ReportCategory, rhs: ReportCategory) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Seçili dönemin rapor hesapları.
struct MonthReport {
    struct TrendPoint: Identifiable {
        let period: YearMonth
        let label: String
        let income: Double
        let expense: Double
        var id: YearMonth { period }
    }

    let period: YearMonth
    let isCurrent: Bool
    let income: Double
    let expense: Double
    let count: Int
    let prevExpense: Double
    let trend: [TrendPoint]
    let expenseByCategory: [(ReportCategory, Double)]
    let incomeByCategory: [(ReportCategory, Double)]
    let paymentBreakdown: [(PaymentMethod, Double)]

    var net: Double { income - expense }

    init(transactions: [TransactionItem], period: YearMonth, nowMillis: Int64 = .nowMillis,
         categoryOf: (TransactionItem) -> ReportCategory = { ReportCategory($0.category) }) {
        self.period = period
        isCurrent = BudgetPeriod.yearMonth(of: nowMillis) == period
        let month = transactions.filter { BudgetPeriod.yearMonth(of: $0.timestampMillis) == period }
        income = month.filter { $0.type == .INCOME }.reduce(0) { $0 + $1.amount }
        expense = month.filter { $0.type == .EXPENSE }.reduce(0) { $0 + $1.amount }
        count = month.count

        // Cari dönemde önceki ayın yalnızca aynı güne kadarki giderleri karşılaştırılır.
        let prev = period.shifted(by: -1)
        let comparisonDay = isCurrent
            ? min(BudgetPeriod.dayIndex(of: nowMillis), BudgetPeriod.lengthDays(prev))
            : BudgetPeriod.lengthDays(prev)
        prevExpense = transactions.filter {
            $0.type == .EXPENSE && BudgetPeriod.yearMonth(of: $0.timestampMillis) == prev &&
            BudgetPeriod.dayIndex(of: $0.timestampMillis) <= comparisonDay
        }.reduce(0) { $0 + $1.amount }

        let shortFormatter = DateFormatter()
        shortFormatter.locale = L10n.locale
        shortFormatter.setLocalizedDateFormatFromTemplate("LLL")
        trend = (-5...0).map { offset in
            let ym = period.shifted(by: offset)
            let items = transactions.filter { BudgetPeriod.yearMonth(of: $0.timestampMillis) == ym }
            let date = BudgetPeriod.calendar.date(from: DateComponents(year: ym.year, month: ym.month + 1, day: 15))!
            return TrendPoint(
                period: ym,
                label: shortFormatter.string(from: date).capitalized(with: L10n.locale),
                income: items.filter { $0.type == .INCOME }.reduce(0) { $0 + $1.amount },
                expense: items.filter { $0.type == .EXPENSE }.reduce(0) { $0 + $1.amount }
            )
        }

        func breakdown(_ type: TransactionType) -> [(ReportCategory, Double)] {
            Dictionary(grouping: month.filter { $0.type == type }, by: categoryOf)
                .map { ($0.key, $0.value.reduce(0) { $0 + $1.amount }) }
                .sorted { $0.1 > $1.1 }
        }
        expenseByCategory = breakdown(.EXPENSE)
        incomeByCategory = breakdown(.INCOME)

        let expenses = month.filter { $0.type == .EXPENSE }
        paymentBreakdown = PaymentMethod.allCases.map { method in
            (method, expenses.filter { $0.paymentMethod == method }.reduce(0) { $0 + $1.amount })
        }
    }
}

private struct KpiTile: View {
    let title: String
    let value: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(GFColor.textSecondary).lineLimit(1)
            Text(value).font(.system(size: 15, weight: .heavy)).foregroundStyle(accent)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(GFColor.divider))
    }
}

/// Rapor kartı (Android: 20 dp köşe, ince çerçeve, 16 dp iç boşluk).
private struct ReportCard<Content: View>: View {
    var spacing: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GFColor.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(GFColor.divider))
    }
}

/// 6 aylık gelir/gider grafiği (Android `SixMonthCashflowChartCard`): 148 pt alan, her ayda yan yana
/// 9 pt genişlikte yeşil ve kırmızı çubuk, altında kısa ay adı.
private struct SixMonthChart: View {
    let points: [MonthReport.TrendPoint]

    var body: some View {
        let totalIncome = points.reduce(0) { $0 + $1.income }
        let totalExpense = points.reduce(0) { $0 + $1.expense }
        let scale = ReportChartMath.barScale(points.flatMap { [$0.income, $0.expense] })
        ReportCard {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("n_6_aylik_gelir_gider")).font(.system(size: 16, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                    Text(L("net", Money.net(totalIncome - totalExpense))).font(.system(size: 11)).foregroundStyle(GFColor.textSecondary)
                }
                Spacer()
                HStack(spacing: 12) {
                    LegendDot(label: L("gelir"), color: GFColor.green)
                    LegendDot(label: L("gider"), color: GFColor.red)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(points) { point in
                    VStack(spacing: 6) {
                        GeometryReader { proxy in
                            HStack(alignment: .bottom, spacing: 3) {
                                bar(ReportChartMath.barRatio(point.income, scale: scale), GFColor.green, proxy.size.height)
                                bar(ReportChartMath.barRatio(point.expense, scale: scale), GFColor.red, proxy.size.height)
                            }
                            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
                        }
                        Text(point.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(GFColor.textSecondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(point.label): \(L("gelir")) \(Money.format(point.income)), \(L("gider")) \(Money.format(point.expense))")
                }
            }
            .frame(height: 148)
        }
    }

    private func bar(_ ratio: Double, _ color: Color, _ height: CGFloat) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4, style: .continuous)
            .fill(color)
            .frame(width: 9, height: max(height, 0) * CGFloat(ratio))
            .animation(.easeOut(duration: 0.36), value: ratio)
    }
}

private struct CategoryBreakdownCard: View {
    @Binding var type: TransactionType
    let entries: [(ReportCategory, Double)]
    @Binding var highlighted: ReportCategory?

    var body: some View {
        let total = entries.reduce(0) { $0 + $1.1 }
        let active = entries.first { $0.0 == highlighted }
        ReportCard {
            HStack {
                Text(L("kategori_dagilimi")).font(.system(size: 16, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                Spacer()
                HStack(spacing: 4) {
                    typeButton(.EXPENSE, L("gider"), GFColor.red)
                    typeButton(.INCOME, L("gelir"), GFColor.green)
                }
                .padding(2)
                .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 10))
                .onChange(of: type) { _, _ in highlighted = nil }
            }

            if entries.isEmpty || total <= 0 {
                Text(type == .EXPENSE ? L("secili_donemde_gider_kaydi") : L("secili_donemde_gelir_kaydi"))
                    .font(.system(size: 12)).foregroundStyle(GFColor.textSecondary)
                    .padding(.vertical, 12)
            } else {
                // Android `Canvas` halkası: 156 pt, 22 pt kalınlıkta yuvarlak uçlu yaylar, dilimler arası 3°.
                ZStack {
                    DonutRing(segments: ReportChartMath.donutSegments(entries.map(\.1)),
                              colors: entries.map { entry in
                                  highlighted == nil || highlighted == entry.0 ? entry.0.color : entry.0.color.opacity(0.25)
                              })
                        .frame(width: 134, height: 134)
                        .accessibilityHidden(true)

                    VStack(spacing: 2) {
                        Text(active?.0.label ?? (type == .EXPENSE ? L("toplam_gider") : L("toplam_gelir")))
                            .font(.system(size: 11)).foregroundStyle(GFColor.textSecondary).lineLimit(1)
                        Text(Money.format(active?.1 ?? total)).font(.system(size: 17, weight: .heavy))
                            .foregroundStyle(active?.0.color ?? GFColor.textPrimary).lineLimit(1).minimumScaleFactor(0.6)
                        Text(Money.percent(Int(((active?.1 ?? total) / total * 100).rounded())))
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(GFColor.textSecondary)
                    }
                    .frame(maxWidth: 104)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 176)

                VStack(spacing: 8) {
                    ForEach(entries, id: \.0) { category, value in
                        let isActive = highlighted == category
                        Button {
                            highlighted = isActive ? nil : category
                        } label: {
                            HStack(spacing: 0) {
                                Circle().fill(category.color).frame(width: 9, height: 9)
                                Image(systemName: category.symbol)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(category.color)
                                    .frame(width: 20)
                                    .padding(.leading, 10)
                                    .padding(.trailing, 8)
                                Text(category.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(GFColor.textPrimary).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(Money.percent(Int((value / total * 100).rounded())))
                                    .font(.system(size: 12)).foregroundStyle(GFColor.textSecondary)
                                    .padding(.trailing, 10)
                                Text(Money.format(value)).font(.system(size: 13, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(isActive ? GFColor.cardActive : GFColor.surface, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(isActive ? category.color : GFColor.divider))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isActive ? .isSelected : [])
                    }
                }
            }
        }
    }
}

/// Halka grafik yayları: çizgi ortası 134 pt çapta, 22 pt kalınlık (dış çap 156 pt), saat 12'den saat yönünde.
private struct DonutRing: View {
    let segments: [ReportChartMath.DonutSegment]
    let colors: [Color]

    var body: some View {
        ZStack {
            ForEach(segments.indices, id: \.self) { index in
                let segment = segments[index]
                let from = CGFloat((segment.start + 90) / 360)
                let to = CGFloat((segment.start + 90 + segment.sweep) / 360)
                Circle()
                    .trim(from: from, to: to)
                    .stroke(index < colors.count ? colors[index] : Color.clear,
                            style: StrokeStyle(lineWidth: 22, lineCap: .round))
            }
        }
        // Circle'ın yolu saat 3'ten başlar; -90° döndürünce 0 noktası saat 12 olur.
        .rotationEffect(.degrees(-90))
    }
}

private extension CategoryBreakdownCard {
    /// Gider / gelir seçimi: seçili olan kendi renginde (kırmızı / yeşil) vurgulanır.
    func typeButton(_ option: TransactionType, _ title: String, _ color: Color) -> some View {
        let selected = type == option
        return Button { type = option } label: {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(selected ? color : GFColor.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(selected ? color.opacity(0.22) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PaymentMethodCard: View {
    let total: Double
    let items: [(PaymentMethod, Double)]

    var body: some View {
        ReportCard(spacing: 12) {
            HStack {
                Text(L("odeme_yontemi_kirilimi")).font(.system(size: 16, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                Spacer()
                Text(L("gider_bazli")).font(.system(size: 11)).foregroundStyle(GFColor.textSecondary)
            }
            ForEach(items, id: \.0) { method, amount in
                let ratio = total > 0 ? min(max(amount / total, 0), 1) : 0
                VStack(spacing: 5) {
                    HStack(spacing: 8) {
                        Image(systemName: method.symbol).font(.system(size: 13)).foregroundStyle(color(method)).frame(width: 18)
                        Text(method.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(GFColor.textPrimary)
                        Spacer()
                        Text("\(Money.format(amount)) (\(Money.percent(Int((ratio * 100).rounded()))))")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(GFColor.textSecondary)
                    }
                    ProgressBar(value: ratio, color: color(method), height: 6)
                }
            }
        }
    }

    private func color(_ method: PaymentMethod) -> Color {
        switch method {
        case .CREDIT_CARD: return GFColor.orange
        case .DEBIT_CARD: return GFColor.blue
        case .CASH: return GFColor.green
        }
    }
}

private struct InsightsCard: View {
    let report: MonthReport

    var body: some View {
        let comparison = report.isCurrent ? L("onceki_ayin_ayni_gunune") : L("onceki_aya_gore")
        let firstLetter: String = comparison.prefix(1).uppercased(with: L10n.locale)
        let capitalized: String = firstLetter + String(comparison.dropFirst())
        let diff = report.expense - report.prevExpense
        let hasPrev = report.prevExpense > 0
        let diffText: String = {
            if !hasPrev { return L("onceki_aya_ait_gider") }
            if diff > 0 { return L("daha_fazla_gider_olustu", capitalized, Money.format(diff)) }
            if diff < 0 { return L("daha_az_gider_olustu", capitalized, Money.format(abs(diff))) }
            return L("giderlerin_ayni_seviyede", comparison)
        }()
        let top = report.expenseByCategory.first?.0
        // Açık türlü ara değerler: uzun `?:` zincirleri görünüm içinde derleyiciyi yavaşlatıyordu.
        let trend: (symbol: String, color: Color) = {
            if !hasPrev { return ("info.circle", GFColor.textSecondary) }
            if diff <= 0 { return ("chart.line.downtrend.xyaxis", GFColor.green) }
            return ("chart.line.uptrend.xyaxis", GFColor.orange)
        }()
        let balanceText: String = report.income >= report.expense
            ? L("gelirler_giderleri_tutarinda", Money.format(report.income - report.expense))
            : L("giderler_gelirleri_tutarinda", Money.format(report.expense - report.income))

        ReportCard(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 16)).foregroundStyle(GFColor.accent)
                Text(L("ozet_icgoruler")).font(.system(size: 15, weight: .bold)).foregroundStyle(GFColor.textPrimary)
            }
            if let top {
                bullet(top.symbol, top.color, L("bu_ay_en_yuksek", top.label))
            }
            bullet(trend.symbol, trend.color, diffText)
            bullet("wallet.pass", report.income >= report.expense ? GFColor.green : GFColor.red, balanceText)
        }
    }

    private func bullet(_ symbol: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(color).frame(width: 20)
            Text(text).font(.system(size: 12)).lineSpacing(3).foregroundStyle(GFColor.textPrimary.opacity(0.9))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 12))
    }
}
