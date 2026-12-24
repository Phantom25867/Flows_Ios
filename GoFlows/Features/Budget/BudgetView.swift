import SwiftUI

/// Bütçe planlama (Android `ButceContent`): dönem kokpiti, kategori limitleri,
/// sabit/planlı ödemeler ve birikim hedefi. Hesaplar Genel Bakış ile aynı `BudgetMath.snapshot`'tan gelir.
/// Bütçe sekmesinde açılacak bölüm; Genel Bakış kartlarından ve Ayarlar'dan gelinir (Android `BudgetSection`).
enum BudgetSection: Hashable, Identifiable {
    case top, limits, recurring, savings
    /// Tek bölümlük sayfa `fullScreenCover(item:)` ile açılır.
    var id: Self { self }
}

struct BudgetView: View {
    let store: FinanceStore
    let onQuickAdd: (TransactionCategory) -> Void
    /// Verilirse o bölüme kaydırılır ve boşaltılır.
    @Binding var focus: BudgetSection?
    /// Genel Bakış kartından açılan tek bölümlük sayfa (Android `ButceContent(onlySection:)`): dönem gezgini ve
    /// yalnızca kategori limitleri (`.limits`) ya da yalnızca sabit ödemeler (`.recurring`). nil ise tüm Bütçe sayfası.
    var onlySection: BudgetSection? = nil

    @State private var period = BudgetPeriod.current
    @State private var editingCategory: TransactionCategory?
    @State private var showSavingsEditor = false
    @State private var showMonthlyLimitEditor = false
    /// Eklenmek üzere olan birikim; bütçeden düşülsün mü diye sorulur (Android `SavingsSourceDialog`).
    @State private var pendingBoost: Double?
    @State private var toast: String?

    var body: some View {
        let display = store.displayTransactions
        let isCurrent = period == BudgetPeriod.current
        let snapshot = BudgetMath.snapshot(transactions: display, savingsContributions: store.savingsContributions, period: period)
        let monthItems = display.filter { BudgetPeriod.yearMonth(of: $0.timestampMillis) == period }
        // Kendi kategorilerin harcaması "Diğer" limitine sayılmaz (Android `BudgetScreen`, bildirimle aynı kural).
        let spentByCategory = BudgetAlerts.periodSpending(transactions: monthItems, period: period).byCategory
        let limits = store.categoryLimits

        ScrollViewReader { proxy in
        ScrollView {
            VStack(spacing: 12) {
                MonthNavigator(period: $period).id(BudgetSection.top)

                if onlySection == nil {
                    BudgetCockpitCard(snapshot: snapshot, isCurrent: isCurrent)

                    MonthlyLimitCard(
                        status: MonthlyLimitStatus(periodItems: monthItems, limit: store.monthlyLimit,
                                                   remainingDays: snapshot.remainingDays, isCurrent: isCurrent),
                        onEdit: { showMonthlyLimitEditor = true }
                    )
                }

                if shows(.limits) {
                    limitsHeader(limits: limits, spent: spentByCategory).id(BudgetSection.limits)

                    ForEach(TransactionCategory.allCases.filter(\.canHaveLimit)) { category in
                        VStack(alignment: .leading, spacing: 6) {
                            CategoryBudgetCard(
                                category: category,
                                spent: spentByCategory[category] ?? 0,
                                limit: limits[category],
                                onTap: { editingCategory = category },
                                onQuickAdd: { onQuickAdd(category) }
                            )
                            // Kendi kategorilerin harcaması "Diğer" limitine sayılmaz; ne kadar harcandığı
                            // burada adıyla gösterilir (Android a03e5ff, 464c9db).
                            if category == .GENERAL, let summary = customCategorySummary(monthItems) {
                                Text(summary)
                                    .font(.system(size: 12))
                                    .foregroundStyle(GFColor.textSecondary)
                                    .padding(.horizontal, 12)
                            }
                        }
                    }
                }

                if shows(.recurring) {
                    RecurringObligationsCard(
                        store: store,
                        transactions: display,
                        period: period,
                        isCurrent: isCurrent,
                        onMarkPaid: { template in
                            store.markRecurringPaid(template)
                            toast = L("odendi_olarak_islendi", store.displayTitle(template))
                        }
                    )
                    .id(BudgetSection.recurring)
                }

                if onlySection == nil {
                    SavingsGoalCard(
                        current: store.savingsCurrent,
                        target: store.savingsTarget,
                        suggestedBoost: isCurrent
                            ? SavingsBoost.suggested(safeToSpend: snapshot.safeToSpend,
                                                     current: store.savingsCurrent, target: store.savingsTarget)
                            : 0,
                        onBoost: { amount in pendingBoost = amount },
                        onEdit: { showSavingsEditor = true }
                    )
                    .id(BudgetSection.savings)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            // Sekmede alt çubuğun altında kalmasın; tam ekran tek bölümlük sayfada alt çubuk yok.
            .padding(.bottom, onlySection == nil ? 90 : 32)
        }
        .onChange(of: focus, initial: true) { _, section in
            guard let section else { return }
            focus = nil
            // Sekme yeni açılıyorsa önce yerleşim tamamlansın.
            DispatchQueue.main.async { withAnimation { proxy.scrollTo(section, anchor: .top) } }
        }
        }
        .onChange(of: store.settings.budgetStartDay) { _, _ in period = BudgetPeriod.current }
        .background(GFColor.background.ignoresSafeArea())
        .sheet(item: $editingCategory) { category in
            CategoryLimitEditor(
                category: category,
                spent: spentByCategory[category] ?? 0,
                currentLimit: limits[category],
                onSave: { store.setCategoryLimit(category, $0) }
            )
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showMonthlyLimitEditor) {
            MonthlyLimitEditor(store: store).presentationDetents([.medium])
        }
        .sheet(isPresented: $showSavingsEditor) {
            SavingsEditor(store: store).presentationDetents([.medium])
        }
        .alert(L("birikim_kaynak_sor"), isPresented: Binding(get: { pendingBoost != nil },
                                                             set: { if !$0 { pendingBoost = nil } }),
               presenting: pendingBoost) { amount in
            Button(L("birikim_kaynak_butce")) { addSavings(amount, fromBudget: true) }
            Button(L("birikim_kaynak_disari")) { addSavings(amount, fromBudget: false) }
            Button(L("vazgec"), role: .cancel) {}
        } message: { amount in
            Text(Money.format(amount))
        }
        .overlay(alignment: .bottom) { ToastView(text: $toast) }
    }

    /// Tek bölümlük sayfada yalnızca o bölüm, tüm sayfada her bölüm gösterilir.
    private func shows(_ section: BudgetSection) -> Bool {
        onlySection == nil || onlySection == section
    }

    private func addSavings(_ amount: Double, fromBudget: Bool) {
        let added = store.addSavingsContribution(amount, fromBudget: fromBudget)
        if added > 0 { toast = L("birikim_kumbarasina_eklendi", Money.format(added)) }
    }

    private func customCategorySummary(_ items: [TransactionItem]) -> String? {
        let custom = items.filter { $0.type == .EXPENSE && store.customCategory($0.categoryId) != nil }
        guard !custom.isEmpty else { return nil }
        let sums = Dictionary(grouping: custom) { store.categoryDisplay(for: $0).label }
            .map { ($0.key, $0.value.reduce(0) { $0 + $1.amount }) }
            .sorted { $0.1 > $1.1 }
        let text = sums.map { "\($0.0) \(Money.format($0.1, showDecimals: false))" }.joined(separator: " · ")
        return L("ozel_kategoriler_diger_icinde", text)
    }

    private func limitsHeader(limits: [TransactionCategory: Double], spent: [TransactionCategory: Double]) -> some View {
        let planned = limits.values.reduce(0, +)
        let trackedSpent = limits.keys.reduce(0) { $0 + (spent[$1] ?? 0) }
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("kategori_limitleri")).font(.system(size: 16, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                Text(planned > 0
                     ? L("limit_tanimli_harcama", Money.format(trackedSpent), Money.format(planned))
                     : L("kategoriye_dokunarak_aylik_limit"))
                    .font(.caption2)
                    .foregroundStyle(GFColor.textSecondary)
            }
            Spacer()
            Menu {
                ForEach(TransactionCategory.allCases.filter(\.canHaveLimit)) { category in
                    Button {
                        editingCategory = category
                    } label: {
                        Label(limits[category].map { "\(category.label) · \(Money.format($0, showDecimals: false))" }
                              ?? L("limit_yok", category.label), systemImage: category.symbol)
                    }
                }
            } label: {
                Label(L("duzenle"), systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(GFColor.divider))
            }
        }
        .padding(.horizontal, 2)
    }
}

// MARK: - Kokpit

private struct BudgetCockpitCard: View {
    let snapshot: MonthBudgetSnapshot
    let isCurrent: Bool

    var body: some View {
        let fixed = snapshot.fixedExpense + snapshot.unpaidRecurringReserve
        let variable = snapshot.variableExpense
        let savings = snapshot.savingsAllocated
        let income = snapshot.income
        let allocated = fixed + variable + savings
        let base = max(income, allocated, 1)
        let timeProgress = min(max(Double(snapshot.elapsedDays) / Double(max(snapshot.daysInMonth, 1)), 0), 1)
        let usage = income > 0 ? min(max(allocated / income, 0), 1.5) : 0
        let spendingFast = isCurrent && income > 0 && usage > timeProgress + 0.12
        let hero: Color = snapshot.safeToSpend < 0 ? GFColor.red : (spendingFast ? GFColor.orange : GFColor.green)

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(snapshot.safeToSpend >= 0 ? L("harcanabilir_net_butce") : L("butce_asimi"))
                        .font(.caption).foregroundStyle(GFColor.textSecondary)
                    Text(Money.net(snapshot.safeToSpend))
                        .font(.system(size: 28, weight: .heavy)).foregroundStyle(hero)
                        .minimumScaleFactor(0.6).lineLimit(1)
                    Text(subtitle(income: income))
                        .font(.caption).foregroundStyle(GFColor.textMuted)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(L("kullanim")).font(.caption2).foregroundStyle(GFColor.textSecondary)
                    Text(income > 0 ? Money.percent(Int((allocated / income * 100).rounded())) : "—")
                        .font(.headline).foregroundStyle(hero)
                }
                .padding(10)
                .background(hero.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(hero.opacity(0.4)))
            }

            // Gelirin sabit / değişken / birikim olarak dağılımı.
            GeometryReader { geo in
                HStack(spacing: 2) {
                    segment(fixed / base, GFColor.blue, geo.size.width)
                    segment(variable / base, GFColor.red, geo.size.width)
                    segment(savings / base, GFColor.orange, geo.size.width)
                    Spacer(minLength: 0)
                }
                .frame(height: 8)
                .background(GFColor.green.opacity(0.22), in: Capsule())
                .clipShape(Capsule())
            }
            .frame(height: 8)

            // Android gibi dört açıklama tek satırda, sığmazsa yatay kaydırılır.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    LegendDot(label: L("gelir_2", Money.format(income)), color: GFColor.green)
                    LegendDot(label: L("sabit", Money.format(fixed)), color: GFColor.blue)
                    LegendDot(label: L("degisken", Money.format(variable)), color: GFColor.red)
                    LegendDot(label: L("birikim_2", Money.format(savings)), color: GFColor.orange)
                }
            }

            if spendingFast {
                Label(L("ay_tamamlandi_gider_ve", Int((timeProgress * 100).rounded()), Int((usage * 100).rounded())),
                      systemImage: "speedometer")
                    .labelStyle(WarningLabelStyle())
                    .font(.system(size: 11))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(GFColor.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(GFColor.orange.opacity(0.4)))
            }
        }
        .padding(16)
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(GFColor.divider))
    }

    private func subtitle(income: Double) -> String {
        guard isCurrent else { return L("donem_sonu_net_butce") }
        if snapshot.safeToSpend > 0 {
            return LP("gun_kaldi_gunluk_guvenli", snapshot.remainingDays, snapshot.remainingDays, Money.format(snapshot.dailySafeLimit))
        }
        // Hiç kayıt yokken "aşıyor" uyarısı yanıltıcı olur.
        if income <= 0 && snapshot.totalExpense <= 0 && snapshot.unpaidRecurringReserve <= 0 { return L("bu_ay_icin_henuz") }
        return L("mevcut_giderler_ve_planli")
    }

    private func segment(_ ratio: Double, _ color: Color, _ width: CGFloat) -> some View {
        let r = min(max(ratio, 0), 1)
        return Rectangle().fill(color).frame(width: r > 0 ? max(width * r, 3) : 0)
    }
}

/// Uyarı satırı: turuncu simge, okunur metin rengi.
private struct WarningLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.foregroundStyle(GFColor.orange)
            configuration.title.foregroundStyle(GFColor.textPrimary)
        }
    }
}

// MARK: - Kategori kartı ve limit düzenleyici

private struct CategoryBudgetCard: View {
    let category: TransactionCategory
    let spent: Double
    let limit: Double?
    let onTap: () -> Void
    let onQuickAdd: () -> Void

    var body: some View {
        let hasLimit = (limit ?? 0) > 0
        let ratio = hasLimit ? spent / limit! : 0
        let status: Color = !hasLimit ? GFColor.textSecondary : (ratio >= 1 ? GFColor.red : (ratio >= 0.78 ? GFColor.orange : GFColor.green))

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                CategoryIcon(symbol: category.symbol, color: category.color)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(category.label).font(.system(size: 14, weight: .bold)).foregroundStyle(GFColor.textPrimary).lineLimit(1)
                        if let limit, hasLimit {
                            let remaining = limit - spent
                            Text(remaining >= 0 ? L("kalan", Money.format(remaining)) : L("asim", Money.format(abs(remaining))))
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(status).lineLimit(1)
                        }
                    }
                    Text(hasLimit ? "\(Money.format(spent)) / \(Money.format(limit!))" : L("harcanan_limit_tanimlanmadi", Money.format(spent)))
                        .font(.caption).foregroundStyle(GFColor.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(action: onQuickAdd) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(GFColor.textPrimary)
                        .frame(width: 32, height: 32)
                        .background(GFColor.surface, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("harcamasi_ekle", category.label))
            }
            if hasLimit {
                ProgressBar(value: ratio, color: status, height: 6)
            }
        }
        .padding(14)
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(hasLimit && ratio >= 1 ? GFColor.red.opacity(0.55) : GFColor.divider))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}

/// Limit düzenleyicinin ana para birimine göre kaydırıcı adımı, üst sınırı ve hazır tutarları.
private struct LimitScale {
    let step: Double
    let max: Double
    let presets: [Double]

    static func of(_ currency: AppCurrency) -> LimitScale {
        switch currency {
        case .TRY: return LimitScale(step: 250, max: 300_000, presets: [1_500, 3_000, 5_000, 10_000])
        case .JPY: return LimitScale(step: 1_000, max: 1_500_000, presets: [10_000, 30_000, 50_000, 100_000])
        // Değeri düşük birimlerde eski 20.000 üst sınırı gerçekçi bir aylık limite bile yetmiyordu (Android ile aynı).
        case .KRW: return LimitScale(step: 10_000, max: 30_000_000, presets: [200_000, 500_000, 1_000_000, 2_000_000])
        case .HUF: return LimitScale(step: 5_000, max: 10_000_000, presets: [50_000, 100_000, 200_000, 500_000])
        case .INR: return LimitScale(step: 500, max: 2_000_000, presets: [5_000, 10_000, 20_000, 50_000])
        // 1 ABD doları ≈ 16.000 rupiah, ≈ 4.000 Kolombiya pesosu, ≈ 900-1.000 Şili / Arjantin pesosu (Android ile aynı).
        case .IDR: return LimitScale(step: 50_000, max: 100_000_000, presets: [500_000, 1_000_000, 2_500_000, 5_000_000])
        case .COP: return LimitScale(step: 10_000, max: 50_000_000, presets: [200_000, 500_000, 1_000_000, 2_000_000])
        case .CLP, .ARS: return LimitScale(step: 5_000, max: 20_000_000, presets: [50_000, 100_000, 250_000, 500_000])
        case .KZT: return LimitScale(step: 5_000, max: 10_000_000, presets: [50_000, 100_000, 200_000, 500_000])
        case .PHP, .THB, .UAH: return LimitScale(step: 100, max: 500_000, presets: [2_000, 5_000, 10_000, 20_000])
        case .CZK, .TWD, .MXN, .ZAR: return LimitScale(step: 100, max: 500_000, presets: [2_000, 5_000, 10_000, 20_000])
        case .SEK, .NOK, .DKK, .CNY, .HKD: return LimitScale(step: 50, max: 200_000, presets: [1_000, 2_500, 5_000, 10_000])
        case .BRL, .PLN, .RON, .AED, .SAR, .ILS, .MYR, .PEN, .MOP, .GEL: return LimitScale(step: 25, max: 100_000, presets: [500, 1_000, 2_500, 5_000])
        default: return LimitScale(step: 10, max: 20_000, presets: [100, 250, 500, 1_000])
        }
    }

    /// Elle yazılabilecek en yüksek limit; kaydırıcının üst sınırından bağımsızdır.
    static let maxTyped: Double = 999_999_999
}

private struct CategoryLimitEditor: View {
    let category: TransactionCategory
    let spent: Double
    let currentLimit: Double?
    let onSave: (Double?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var value: Double
    @State private var text: String
    private let scale = LimitScale.of(MoneyPreferences.main)

    init(category: TransactionCategory, spent: Double, currentLimit: Double?, onSave: @escaping (Double?) -> Void) {
        self.category = category
        self.spent = spent
        self.currentLimit = currentLimit
        self.onSave = onSave
        let scale = LimitScale.of(MoneyPreferences.main)
        let initial = currentLimit ?? (spent > 0 ? spent * 1.25 : scale.presets[1])
        _value = State(initialValue: min(max(initial, scale.step), scale.max))
        _text = State(initialValue: Money.inputText(Money.roundToCurrency(initial, MoneyPreferences.main)))
    }

    /// Yazılan limit ülkenin ayraçlarıyla çözülür ("60.000" veya "60.000,50"); kaydırıcı sınırını aşabilir.
    private var parsed: Double? {
        guard let v = Money.parseInput(text).map({ Money.roundToCurrency($0, MoneyPreferences.main) }),
              v > 0, v <= LimitScale.maxTyped else { return nil }
        return v
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    CategoryIcon(symbol: category.symbol, color: category.color, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("aylik_limiti", category.label)).font(.headline)
                        Text(L("bu_ayki_mevcut_harcama", Money.format(spent))).font(.caption).foregroundStyle(GFColor.textSecondary)
                    }
                }
                TextField(L("aylik_tavan_tutar", MoneyPreferences.main.symbol), text: $text)
                    .keyboardType(.decimalPad)
                    .font(.title2.bold())
                    .padding(12)
                    .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(parsed == nil && !text.isEmpty ? GFColor.red : .clear))
                    .onChange(of: text) { _, raw in
                        if raw.count > 16 { text = String(raw.prefix(16)) }
                        if let v = parsed { value = min(max(v, scale.step), scale.max) }
                    }
                // Kaydırıcının iki yanında bir adım azalt / artır (Android `CategoryLimitEditorSheet`).
                HStack(spacing: 2) {
                    stepButton("minus", label: L("limit_azalt"), enabled: value > scale.step) { setValue(value - scale.step) }
                    Slider(value: Binding(get: { value }, set: { newValue in
                        let stepped = (newValue / scale.step).rounded() * scale.step
                        value = stepped
                        text = Money.inputText(stepped)
                    }), in: scale.step...scale.max)
                    .tint(category.color)
                    stepButton("plus", label: L("limit_artir"), enabled: value < scale.max) { setValue(value + scale.step) }
                }
                HStack {
                    ForEach(scale.presets, id: \.self) { preset in
                        Button(Money.format(preset, showDecimals: false, ignorePrivacy: true)) {
                            value = preset
                            text = Money.inputText(preset)
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .tint(GFColor.textMuted)
                    }
                }
                Spacer()
                HStack {
                    if currentLimit != nil {
                        Button(L("limiti_kaldir"), role: .destructive) {
                            onSave(nil)
                            dismiss()
                        }
                        .buttonStyle(.bordered)
                    }
                    Spacer()
                    Button(L("limiti_kaydet")) {
                        onSave(parsed)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(category.color)
                    .disabled(parsed == nil)
                }
            }
            .padding(20)
            .background(GFColor.surface.opacity(0.4).ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("vazgec")) { dismiss() } }
            }
        }
    }

    /// Android `setSliderLimit`: kaydırıcı sınırları içinde kalır, metin alanı da güncellenir.
    private func setValue(_ newValue: Double) {
        let clamped = min(max(newValue, scale.step), scale.max)
        value = clamped
        text = Money.inputText(clamped)
    }

    /// −/+ düğmesi (Android `limit_azalt` / `limit_artir`).
    private func stepButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(category.color)
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

// MARK: - Sabit ödemeler

private struct RecurringObligationsCard: View {
    let store: FinanceStore
    let transactions: [TransactionItem]
    let period: YearMonth
    let isCurrent: Bool
    let onMarkPaid: (TransactionItem) -> Void

    var body: some View {
        var seen = Set<String>()
        let templates = transactions
            .filter { $0.type == .EXPENSE && $0.isRecurring }
            .sorted { $0.timestampMillis > $1.timestampMillis }
            .filter { seen.insert($0.recurringKey).inserted }
        var paidCounts: [String: Int] = [:]
        for item in transactions where item.type == .EXPENSE && item.isRecurring && BudgetPeriod.yearMonth(of: item.timestampMillis) == period {
            paidCounts[item.recurringKey, default: 0] += 1
        }
        // Öngörü planın ilk kaydından başlar; şablon (en yeni kayıt) yalnızca sıklık ve tutar içindir.
        let planStarts = BudgetMath.planStarts(transactions)
        let totalPlanned = templates.reduce(0) { sum, item in
            sum + item.amount * Double(BudgetMath.expectedOccurrences(item, in: period, planStartMillis: planStarts[item.recurringKey]))
        }

        return GFCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(L("sabit_planli_odemeler"), systemImage: "repeat")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(GFColor.textPrimary)
                    Spacer()
                    Text(Money.format(totalPlanned)).font(.subheadline.weight(.heavy)).foregroundStyle(GFColor.blue)
                }
                if templates.isEmpty {
                    Text(L("ilk_tekrarlayan_islemi_ekledigin")).font(.caption).foregroundStyle(GFColor.textSecondary)
                } else {
                    ForEach(templates) { item in
                        let expected = BudgetMath.expectedOccurrences(item, in: period, planStartMillis: planStarts[item.recurringKey])
                        let paid = min(paidCounts[item.recurringKey] ?? 0, expected)
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.displayTitle(item)).font(.subheadline.weight(.semibold)).foregroundStyle(GFColor.textPrimary).lineLimit(1)
                                Text("\(store.categoryDisplay(for: item).label) • \(Money.format(item.amount)) • \(frequencyLabel(item))")
                                    .font(.caption2).foregroundStyle(GFColor.textSecondary).lineLimit(1)
                                Text(L("odeme", paid, expected)).font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(expected > 0 && paid >= expected ? GFColor.green : GFColor.textSecondary)
                            }
                            Spacer()
                            if expected > 0 && paid >= expected {
                                Label(L("tamamlandi"), systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 11, weight: .bold)).foregroundStyle(GFColor.green)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(GFColor.green.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                            } else if isCurrent && expected > paid {
                                Button(L("odeme_ekle")) { onMarkPaid(item) }
                                    .font(.caption.bold())
                                    .foregroundStyle(GFColor.orange)
                                    .buttonStyle(.borderless)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
    }

    private func frequencyLabel(_ item: TransactionItem) -> String {
        switch item.recurringFrequency {
        case .DAILY: return L("her_gun")
        case .WEEKLY:
            var calendar = Calendar.current
            calendar.locale = L10n.locale
            let name = calendar.weekdaySymbols[min(max(item.recurringDayOfWeek, 1), 7) - 1]
            return L("her", name)
        case .MONTHLY: return L("ayin_gunu", min(max(item.recurringDayOfMonth, 1), 31))
        }
    }
}

// MARK: - Birikim

/// Birikim hedefi kartı (Android `SavingsGoalBudgetCard`); Bütçe ve Birikim ekranları ortak kullanır.
struct SavingsGoalCard: View {
    let current: Double
    let target: Double
    let suggestedBoost: Double
    let onBoost: (Double) -> Void
    let onEdit: () -> Void

    var body: some View {
        let progress = target > 0 ? min(max(current / target, 0), 1) : 0
        GFCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("kumbara_birikim_hedefi")).font(.system(size: 15, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                        Text(target > 0
                             ? "\(Money.format(current)) / \(Money.format(target)) (\(Money.percent(Int((progress * 100).rounded()))))"
                             : L("hedef_belirlenmedi", Money.format(current)))
                            .font(.caption).foregroundStyle(GFColor.textSecondary)
                    }
                    Spacer()
                    Button(action: onEdit) {
                        Image(systemName: "pencil").foregroundStyle(GFColor.textSecondary).frame(width: 36, height: 36)
                    }
                    .accessibilityLabel(L("birikim_hedefini_duzenle"))
                    Button {
                        onBoost(suggestedBoost)
                    } label: {
                        Label(suggestedBoost > 0 ? "+\(Money.format(suggestedBoost))" : L("hedef_tamam"), systemImage: "dollarsign.circle")
                            .font(.caption.bold())
                    }
                    .buttonStyle(.bordered)
                    .tint(GFColor.accent)
                    .disabled(suggestedBoost <= 0)
                }
                ProgressBar(value: progress, color: GFColor.green, height: 7)
            }
        }
    }
}

/// Birikim hedefi ve mevcut birikim düzenleyicisi (Android `SavingsTargetDialog`); Bütçe ve Birikim ekranları ortak.
struct SavingsEditor: View {
    let store: FinanceStore
    @Environment(\.dismiss) private var dismiss
    @State private var currentText: String
    @State private var targetText: String

    init(store: FinanceStore) {
        self.store = store
        _currentText = State(initialValue: Money.inputText(store.savingsCurrent))
        _targetText = State(initialValue: Money.inputText(store.savingsTarget))
    }

    var body: some View {
        let current = Money.parseInput(currentText, allowZero: true)
        let target = Money.parseInput(targetText, allowZero: true)
        NavigationStack {
            Form {
                Section {
                    TextField(L("mevcut_birikim", MoneyPreferences.main.symbol), text: $currentText.limited(to: 16))
                        .keyboardType(.decimalPad)
                } header: {
                    Text(L("mevcut_birikim", MoneyPreferences.main.symbol))
                }
                Section {
                    TextField(L("hedef_tutar", MoneyPreferences.main.symbol), text: $targetText.limited(to: 16))
                        .keyboardType(.decimalPad)
                } header: {
                    Text(L("hedef_tutar", MoneyPreferences.main.symbol))
                }
            }
            .navigationTitle(L("birikim_bilgileri"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("vazgec")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("kaydet")) {
                        if let target { store.setSavingsTarget(target) }
                        if let current { store.setSavingsCurrent(current) }
                        dismiss()
                    }
                    .disabled(current == nil || target == nil)
                }
            }
        }
    }
}

/// Aylık toplam bütçe kartının değerleri (Android `monthlyLimitStatus`).
struct MonthlyLimitStatus {
    let spent: Double
    let limit: Double
    let remaining: Double
    let ratio: Double
    /// Yalnızca içinde bulunulan dönemde: kalan tutarın kalan günlere bölünmüşü.
    let dailyAllowance: Double?

    init(periodItems: [TransactionItem], limit: Double, remainingDays: Int, isCurrent: Bool) {
        spent = periodItems.filter { $0.type == .EXPENSE }.reduce(0) { $0 + $1.amount }
        self.limit = limit
        remaining = limit - spent
        ratio = limit > 0 ? spent / limit : 0
        dailyAllowance = (isCurrent && limit > 0 && remaining > 0) ? remaining / Double(max(remainingDays, 1)) : nil
    }
}

/// Dönemin tamamı için tek harcama sınırı (Android `MonthlyLimitCard`).
private struct MonthlyLimitCard: View {
    let status: MonthlyLimitStatus
    let onEdit: () -> Void

    var body: some View {
        let hasLimit = status.limit > 0
        let color: Color = !hasLimit ? GFColor.textSecondary
            : status.ratio >= 1 ? GFColor.red
            : status.ratio >= 0.8 ? GFColor.orange : GFColor.green
        let subtitle = hasLimit ? "\(Money.format(status.spent)) / \(Money.format(status.limit))" : L("aylik_toplam_butce_yok")
        let remainingText = status.remaining >= 0 ? L("kalan", Money.format(status.remaining))
            : L("asim", Money.format(abs(status.remaining)))
        Button(action: onEdit) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "wallet.pass.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(GFColor.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("aylik_toplam_butce")).font(.system(size: 14, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(GFColor.textSecondary)
                    }
                    Spacer(minLength: 6)
                    if hasLimit {
                        Text(remainingText).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
                    } else {
                        Image(systemName: "pencil").font(.system(size: 14)).foregroundStyle(GFColor.textSecondary)
                            .accessibilityLabel(L("duzenle"))
                    }
                }
                if hasLimit {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(GFColor.surface)
                            Capsule().fill(color).frame(width: geo.size.width * min(max(status.ratio, 0), 1))
                        }
                    }
                    .frame(height: 6)
                    if let daily = status.dailyAllowance {
                        Text(L("aylik_toplam_butce_gunluk", Money.format(daily)))
                            .font(.system(size: 11)).foregroundStyle(GFColor.textSecondary)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GFColor.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(hasLimit && status.ratio >= 1 ? GFColor.red.opacity(0.55) : GFColor.divider))
        }
        .buttonStyle(.plain)
    }
}

private struct MonthlyLimitEditor: View {
    let store: FinanceStore
    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(store: FinanceStore) {
        self.store = store
        _text = State(initialValue: store.monthlyLimit > 0 ? Money.inputText(store.monthlyLimit) : "")
    }

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parsed: Double? = trimmed.isEmpty ? 0 : Money.parseInput(trimmed, allowZero: true)
        NavigationStack {
            Form {
                Section {
                    TextField(L("toplam_sinir", MoneyPreferences.main.symbol), text: $text.limited(to: 16))
                        .keyboardType(.decimalPad)
                } header: {
                    Text(L("toplam_sinir", MoneyPreferences.main.symbol))
                } footer: {
                    Text(L("aylik_toplam_butce_aciklama"))
                }
            }
            .navigationTitle(L("aylik_toplam_butce"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("vazgec")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("kaydet")) {
                        if let parsed { store.setMonthlyLimit(parsed) }
                        dismiss()
                    }
                    .disabled(parsed == nil)
                }
            }
        }
    }
}

/// Kısa süreli bilgi mesajı (Android Snackbar karşılığı).
struct ToastView: View {
    @Binding var text: String?

    var body: some View {
        if let message = text {
            Text(message)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.bottom, 100)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: message) {
                    try? await Task.sleep(for: .seconds(2.2))
                    // Yeni bir mesaj gelince bu görev iptal edilir; iptalde silinirse yeni mesaj hemen kaybolurdu.
                    guard !Task.isCancelled else { return }
                    withAnimation { text = nil }
                }
        }
    }
}
