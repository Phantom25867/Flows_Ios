import SwiftUI
import UniformTypeIdentifiers

// AİLE BÜTÇESİ
// Kişisel bütçeden ayrı, üyelerin birlikte gördüğü ortak alan (Android `FamilyScreen`). Veri modeli:
// Flows_Web docs/veri-modeli.md → "Aile bütçesi"; Firestore katmanı `FamilyRepository`.

/// Genel Bakış'taki Aile kartının değerleri.
struct FamilyCardSummary: Equatable {
    let name: String
    let memberCount: Int
    let expense: Double
    let currency: AppCurrency

    /// Aile yoksa nil.
    @MainActor
    init?(repository: FamilyRepository, rates: ExchangeRates?, fallback: AppCurrency) {
        guard let household = repository.household else { return nil }
        name = household.name
        memberCount = household.memberUids.count
        expense = repository.periodSummary(rates: rates)?.expense ?? 0
        currency = AppCurrency.fromCode(household.mainCurrency) ?? fallback
    }
}

/// Aile kartının ve aile ekranının vurgu rengi (Android: koyu #E29AAE, açık #B04A68).
enum FamilyColors {
    static var accent: Color { GFColor.isLight ? Color(hex: "#B04A68") : Color(hex: "#E29AAE") }

    /// Limit doluluk rengi: limit yok mavi, %80 turuncu, aşıldı kırmızı.
    static func limit(_ ratio: Double?) -> Color {
        guard let ratio else { return GFColor.blue }
        if ratio >= 1 { return GFColor.red }
        if ratio >= 0.8 { return GFColor.orange }
        return GFColor.green
    }
}

extension FamilyRepository {
    /// Aile hesaplarının dönem başlangıç günü: ailenin ortak günü, yoksa (eski aileler) kişisel bütçe günü.
    var periodStartDay: Int {
        household?.effectivePeriodStartDay(personal: BudgetPeriod.startDay) ?? BudgetPeriod.clampStartDay(BudgetPeriod.startDay)
    }

    /// Ailenin şu anki bütçe dönemi ([periodStartDay]'e göre).
    var currentPeriod: YearMonth { BudgetPeriod.yearMonth(of: .nowMillis, startDay: periodStartDay) }

    /// Bu bütçe döneminin aile toplamları (ailenin para biriminde); aile yoksa nil.
    func periodSummary(rates: ExchangeRates?) -> FamilyModels.Summary? {
        guard let household else { return nil }
        let startDay = periodStartDay
        return FamilyModels.summarize(transactions: transactions, household: household, limits: limits, rates: rates,
                                      period: BudgetPeriod.yearMonth(of: .nowMillis, startDay: startDay),
                                      periodOf: { BudgetPeriod.yearMonth(of: $0, startDay: startDay) })
    }

    /// Üyenin görünen adı; ayrılmış üyede saklanan adıyla "Cem (eski üye)", ad saklanmadıysa "Eski üye".
    func memberDisplayName(_ memberUid: String) -> String {
        household?.displayName(of: memberUid) ?? L("fam_former_member")
    }
}

/// Aile bütçesi ekranı: aile yoksa kurma ve davetle katılma; varsa Özet, İşlemler, Limitler, Üyeler.
struct FamilyView: View {
    let store: FinanceStore

    enum Tab: Hashable, CaseIterable {
        case summary, transactions, limits, members

        var label: String {
            switch self {
            case .summary: return L("fam_tab_summary")
            case .transactions: return L("fam_tab_transactions")
            case .limits: return L("fam_tab_limits")
            case .members: return L("fam_tab_members")
            }
        }
    }

    /// İşlem düzenleyicinin açılma isteği (yeni ya da var olan kayıt).
    struct EditorRequest: Identifiable {
        let id = UUID()
        let existing: FamilyModels.FamilyTransaction?
    }

    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .summary
    @State private var busy = false
    @State private var errorText: String?
    @State private var infoText: String?
    @State private var editor: EditorRequest?

    var body: some View {
        NavigationStack {
            Group {
                if let repository = store.family {
                    content(repository)
                } else {
                    // Firebase yapılandırılmamışsa (giriş de yapılamaz) aile alanı yoktur.
                    ContentUnavailableView(L("fam_title"), systemImage: "wifi.slash", description: Text(L("fam_err_offline")))
                }
            }
            .background(GFColor.background.ignoresSafeArea())
            .navigationTitle(store.family?.household?.name ?? L("fam_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("kapat")) { dismiss() }
                }
                if store.family?.household != nil && tab == .transactions {
                    ToolbarItem(placement: .primaryAction) {
                        Button { editor = EditorRequest(existing: nil) } label: { Image(systemName: "plus") }
                            .accessibilityLabel(L("fam_tx_add"))
                    }
                }
            }
            .sheet(item: $editor) { request in
                if let repository = store.family, let household = repository.household {
                    // Başkasının kaydı (yönetici değilse) salt-okunur açılır; düzenleme ve silme kapalı.
                    let canEdit = request.existing.map { household.canEdit($0, by: repository.uid) } ?? true
                    let deletable: FamilyModels.FamilyTransaction? = canEdit ? request.existing : nil
                    FamilyTransactionEditor(
                        existing: request.existing,
                        familyCurrency: AppCurrency.fromCode(household.mainCurrency) ?? store.mainCurrency,
                        addedBy: request.existing.map { repository.memberDisplayName($0.createdBy) },
                        readOnly: !canEdit,
                        onSave: { item in
                            repository.saveTransaction(.init(item: item, createdBy: request.existing?.createdBy ?? repository.uid))
                        },
                        onDelete: deletable.map { tx in { repository.deleteTransaction(tx.id) } }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ repository: FamilyRepository) -> some View {
        VStack(spacing: 0) {
            if repository.syncError {
                FamilyBanner(text: L("fam_sync_error"), color: GFColor.orange) { repository.clearSyncError() }
            }
            if let errorText {
                FamilyBanner(text: errorText, color: GFColor.red) { self.errorText = nil }
            }
            if let infoText {
                FamilyBanner(text: infoText, color: GFColor.green) { self.infoText = nil }
            }

            if let household = repository.household {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                let currency = AppCurrency.fromCode(household.mainCurrency) ?? store.mainCurrency
                switch tab {
                case .summary:
                    FamilySummaryTab(repository: repository, currency: currency, rates: store.rates.rates)
                case .transactions:
                    FamilyTransactionsTab(repository: repository) { editor = EditorRequest(existing: $0) }
                case .limits:
                    FamilyLimitsTab(repository: repository, currency: currency, rates: store.rates.rates)
                case .members:
                    FamilyMembersTab(repository: repository, household: household, currency: currency, busy: busy,
                                     myPhoto: store.profilePhoto, prefs: store.prefs,
                                     profileEmail: store.profileEmail, run: run)
                }
            } else if repository.loading {
                VStack(spacing: 12) {
                    ProgressView().tint(GFColor.accent)
                    Text(L("fam_loading"))
                        .font(.footnote)
                        .foregroundStyle(GFColor.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FamilyNoHouseholdView(defaultCurrency: store.mainCurrency, busy: busy,
                                      onCreate: { name, currency in
                                          run { try await repository.createHousehold(name: name, myName: store.familyMemberName,
                                                                                    mainCurrency: currency.code,
                                                                                    periodStartDay: store.settings.budgetStartDay) }
                                      },
                                      onJoin: { code in join(repository, code) })
            }
        }
    }

    private func join(_ repository: FamilyRepository, _ code: String) {
        run {
            switch try await repository.join(rawCode: code, myName: store.familyMemberName) {
            case .joined:
                tab = .summary
                infoText = L("fam_joined")
            case .invalidCode: errorText = L("fam_err_code_invalid")
            case .notFound: errorText = L("fam_err_code_not_found")
            case .expired: errorText = L("fam_err_code_expired")
            case .alreadyInFamily: errorText = L("fam_err_already")
            case .fullOrDenied: errorText = L("fam_err_full")
            }
        }
    }

    /// Sunucu onayı bekleyen üyelik adımları: meşgul göstergesi ve hata metni burada yönetilir.
    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        errorText = nil
        infoText = nil
        Task { @MainActor in
            do {
                try await action()
            } catch {
                errorText = Self.message(for: error)
            }
            busy = false
        }
    }

    private static func message(for error: Error) -> String {
        switch error as? FamilyRepository.FamilyError {
        case .some(.offline): return L("fam_err_offline")
        case .some(.alreadyInFamily): return L("fam_err_already")
        default:
            return FamilyRepository.isPermissionDenied(error) ? L("fam_err_denied") : L("fam_err_generic")
        }
    }
}

// MARK: - Ortak parçalar

private struct FamilyBanner: View {
    let text: String
    let color: Color
    let onDismiss: () -> Void

    var body: some View {
        Button(action: onDismiss) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle.fill").foregroundStyle(color)
                Text(text).font(.caption).foregroundStyle(GFColor.textPrimary).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "xmark").font(.caption2).foregroundStyle(GFColor.textSecondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }
}

private struct FamilySectionTitle: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 15, weight: .bold)).foregroundStyle(GFColor.textPrimary)
    }
}

private struct FamilyProgressBar: View {
    let ratio: Double?
    /// Verilmezse renk limit durumuna göre seçilir.
    var color: Color? = nil

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(GFColor.divider)
                Capsule()
                    .fill(color ?? FamilyColors.limit(ratio))
                    .frame(width: proxy.size.width * min(max(ratio ?? 0, 0), 1))
            }
        }
        .frame(height: 8)
    }
}

// MARK: - Aile yok: kurma ve katılma

private struct FamilyNoHouseholdView: View {
    let defaultCurrency: AppCurrency
    let busy: Bool
    let onCreate: (String, AppCurrency) -> Void
    let onJoin: (String) -> Void

    @State private var name = ""
    @State private var currency: AppCurrency?
    @State private var code = ""

    var body: some View {
        let selected = currency ?? defaultCurrency
        ScrollView {
            VStack(spacing: 14) {
                GFCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "figure.2.and.child.holdinghands").foregroundStyle(FamilyColors.accent)
                            FamilySectionTitle(text: L("fam_intro_title"))
                        }
                        Text(L("fam_intro_text")).font(.footnote).foregroundStyle(GFColor.textSecondary)
                    }
                }

                GFCard {
                    VStack(alignment: .leading, spacing: 10) {
                        FamilySectionTitle(text: L("fam_create_title"))
                        TextField(L("fam_name_label"), text: $name, prompt: Text(L("fam_name_hint")))
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: name) { _, value in
                                if value.count > FamilyModels.maxNameLength { name = String(value.prefix(FamilyModels.maxNameLength)) }
                            }
                        Text(L("fam_currency_label")).font(.caption.weight(.semibold)).foregroundStyle(GFColor.textSecondary)
                        Menu {
                            ForEach(AppCurrency.byUsage) { option in
                                Button("\(option.symbol)  \(option.displayName(locale: L10n.locale)) (\(option.code))") { currency = option }
                            }
                        } label: {
                            HStack {
                                Text("\(selected.symbol)  \(selected.displayName(locale: L10n.locale)) (\(selected.code))")
                                    .foregroundStyle(GFColor.textPrimary)
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(GFColor.textSecondary)
                            }
                            .padding(10)
                            .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .disabled(busy)
                        Button {
                            onCreate(name, selected)
                        } label: {
                            HStack {
                                Spacer()
                                if busy { ProgressView().tint(GFColor.onAccent) } else { Text(L("fam_create_title")).bold() }
                                Spacer()
                            }
                            .padding(.vertical, 12)
                            .foregroundStyle(GFColor.onAccent)
                            .background(GFColor.accent, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .disabled(busy || FamilyModels.cleanFamilyName(name).isEmpty)
                        .opacity(FamilyModels.cleanFamilyName(name).isEmpty ? 0.5 : 1)
                    }
                }

                GFCard {
                    VStack(alignment: .leading, spacing: 10) {
                        FamilySectionTitle(text: L("fam_join_title"))
                        Text(L("fam_join_hint")).font(.footnote).foregroundStyle(GFColor.textSecondary)
                        HStack(spacing: 10) {
                            TextField(L("fam_code_label"), text: $code)
                                .textFieldStyle(.roundedBorder)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .font(.system(.body, design: .monospaced))
                                .onChange(of: code) { _, value in
                                    let clean = FamilyModels.normalizeInviteCode(value)
                                    if clean != value { code = clean }
                                }
                            Button(L("fam_join_button")) { onJoin(code) }
                                .bold()
                                .foregroundStyle(GFColor.accent)
                                .disabled(busy || code.count != FamilyModels.inviteLength)
                        }
                    }
                }
            }
            .padding(16)
        }
    }
}

// MARK: - Özet

private struct FamilySummaryTab: View {
    let repository: FamilyRepository
    let currency: AppCurrency
    let rates: ExchangeRates?

    var body: some View {
        ScrollView {
            if let summary = repository.periodSummary(rates: rates) {
                VStack(spacing: 14) {
                    totals(summary)
                    members(summary)
                    categories(summary)
                }
                .padding(16)
            }
        }
    }

    private func money(_ value: Double, decimals: Bool = true) -> String {
        Money.format(value, showDecimals: decimals, currency: currency)
    }

    private func totals(_ summary: FamilyModels.Summary) -> some View {
        GFCard {
            VStack(alignment: .leading, spacing: 6) {
                let period = repository.currentPeriod
                Text(BudgetPeriod.title(period)).font(.system(size: 15, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                if let range = BudgetPeriod.rangeText(period, startDay: repository.periodStartDay) {
                    Text(range).font(.caption).foregroundStyle(GFColor.textSecondary)
                }
                Text(L("fam_period_expense")).font(.footnote).foregroundStyle(GFColor.textSecondary)
                Text(money(summary.expense))
                    .font(.system(size: 28, weight: .heavy))
                    .foregroundStyle(GFColor.red)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if summary.income > 0 {
                    Text(L("fam_period_income", money(summary.income))).font(.footnote).foregroundStyle(GFColor.green)
                }
                if summary.totalLimit > 0 {
                    Text(L("fam_limit_of", money(summary.expense), money(summary.totalLimit)))
                        .font(.footnote)
                        .foregroundStyle(GFColor.textSecondary)
                    FamilyProgressBar(ratio: summary.expense / summary.totalLimit)
                }
                if summary.unconvertedCount > 0 {
                    Text(L("fam_unconverted", summary.unconvertedCount)).font(.caption).foregroundStyle(GFColor.orange)
                }
            }
        }
    }

    private func members(_ summary: FamilyModels.Summary) -> some View {
        let highest = summary.members.map(\.expense).max() ?? 0
        return GFCard {
            VStack(alignment: .leading, spacing: 12) {
                FamilySectionTitle(text: L("fam_by_member"))
                ForEach(summary.members, id: \.uid) { member in
                    VStack(spacing: 6) {
                        HStack {
                            Text(repository.memberDisplayName(member.uid))
                                .font(.subheadline)
                                .foregroundStyle(member.isCurrentMember ? GFColor.textPrimary : GFColor.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(money(member.expense)).font(.subheadline.weight(.semibold)).foregroundStyle(GFColor.textPrimary)
                        }
                        // En çok harcayan üyeye göre oran.
                        FamilyProgressBar(ratio: highest > 0 ? member.expense / highest : 0, color: GFColor.accent)
                    }
                }
            }
        }
    }

    private func categories(_ summary: FamilyModels.Summary) -> some View {
        GFCard {
            VStack(alignment: .leading, spacing: 12) {
                FamilySectionTitle(text: L("fam_by_category"))
                if summary.categories.isEmpty {
                    Text(L("fam_no_spending")).font(.footnote).foregroundStyle(GFColor.textSecondary)
                }
                ForEach(summary.categories, id: \.categoryId) { item in
                    let category = TransactionCategory.fromId(item.categoryId) ?? .GENERAL
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            CategoryIcon(symbol: category.symbol, color: category.color, size: 32)
                            Text(category.label).font(.subheadline).foregroundStyle(GFColor.textPrimary).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(item.limit.map { L("fam_limit_of", money(item.spent), money($0, decimals: false)) } ?? money(item.spent))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(GFColor.textPrimary)
                        }
                        if item.limit != nil { FamilyProgressBar(ratio: item.ratio) }
                    }
                }
            }
        }
    }
}

// MARK: - İşlemler

private struct FamilyTransactionsTab: View {
    let repository: FamilyRepository
    let onEdit: (FamilyModels.FamilyTransaction) -> Void

    var body: some View {
        if repository.transactions.isEmpty {
            Text(L("fam_no_transactions"))
                .font(.subheadline)
                .foregroundStyle(GFColor.textSecondary)
                .multilineTextAlignment(.center)
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(repository.transactions) { tx in
                    Button { onEdit(tx) } label: { row(tx) }
                        .buttonStyle(.plain)
                        .listRowBackground(GFColor.card)
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func row(_ tx: FamilyModels.FamilyTransaction) -> some View {
        let item = tx.item
        let category = TransactionCategory.fromId(item.categoryId) ?? .fallback(for: item.type)
        let date = item.date.formatted(.dateTime.day().month(.abbreviated).locale(L10n.locale))
        return HStack(spacing: 12) {
            CategoryIcon(symbol: category.symbol, color: category.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? category.label : item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GFColor.textPrimary)
                    .lineLimit(1)
                Text("\(date) · " + L("fam_added_by", repository.memberDisplayName(tx.createdBy)))
                    .font(.caption)
                    .foregroundStyle(GFColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Money.signedOriginal(item))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(GFColor.amount(item.type))
            if !repository.canEdit(tx) {
                Image(systemName: "lock")
                    .font(.caption2)
                    .foregroundStyle(GFColor.textSecondary)
                    .accessibilityLabel(L("fam_only_owner_edits"))
            }
        }
        .contentShape(Rectangle())
    }
}

/// Aile işlemi ekleme / düzenleme: yalnızca yerleşik kategoriler, hesap seçimi ve transfer yok.
private struct FamilyTransactionEditor: View {
    let existing: FamilyModels.FamilyTransaction?
    let familyCurrency: AppCurrency
    let addedBy: String?
    /// Kaydı ekleyen ya da yönetici değilse: alanlar kapalı, kaydet ve sil yok.
    let readOnly: Bool
    let onSave: (TransactionItem) -> Void
    let onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var type: TransactionType = .EXPENSE
    @State private var amountText = ""
    @State private var currency: AppCurrency = .TRY
    @State private var title = ""
    @State private var categoryId = FamilyModels.expenseCategoryIds[0]
    @State private var date = Date()
    @State private var note = ""
    @State private var confirmDelete = false
    @State private var loaded = false
    @FocusState private var amountFocused: Bool

    /// Para biriminin hanesine yuvarlanmış tutar; sıfıra düşen tutar geçersizdir.
    private var amount: Double? {
        Money.parseInput(amountText).map { Money.roundToCurrency($0, currency) }.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Alan bırakılınca veya para birimi değişince tutarı "60.000,00" biçimine getirir.
    private func formatAmountText() {
        guard !readOnly, let value = Money.parseInput(amountText) else { return }
        amountText = Money.moneyInputText(Money.roundToCurrency(value, currency), currency: currency)
    }

    private var categories: [TransactionCategory] {
        (type == .INCOME ? FamilyModels.incomeCategoryIds : FamilyModels.expenseCategoryIds).compactMap { TransactionCategory.fromId($0) }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let addedBy {
                    Section {
                        Label(L("fam_added_by", addedBy), systemImage: "person.crop.circle")
                            .font(.footnote)
                            .foregroundStyle(GFColor.textSecondary)
                        if readOnly {
                            Label(L("fam_only_owner_edits"), systemImage: "lock")
                                .font(.footnote)
                                .foregroundStyle(GFColor.textSecondary)
                        }
                    }
                }
                Section {
                    Picker("", selection: $type) {
                        Text(L("gider_2")).tag(TransactionType.EXPENSE)
                        Text(L("gelir_3")).tag(TransactionType.INCOME)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .onChange(of: type) { _, newType in
                        if !FamilyModels.isBuiltInCategory(categoryId, type: newType) {
                            categoryId = (newType == .INCOME ? FamilyModels.incomeCategoryIds : FamilyModels.expenseCategoryIds)[0]
                        }
                    }

                    HStack(spacing: 8) {
                        Menu {
                            ForEach(AppCurrency.byUsage) { option in
                                Button("\(option.symbol)  \(option.displayName(locale: L10n.locale)) (\(option.code))") { currency = option }
                            }
                        } label: {
                            Text(currency.symbol)
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(GFColor.amount(type))
                                .frame(minWidth: 44)
                        }
                        .accessibilityLabel(L("para_birimini_degistir"))
                        TextField(L("fam_tx_amount"), text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .focused($amountFocused)
                            .onChange(of: amountFocused) { _, focused in
                                if !focused { formatAmountText() }
                            }
                            .onChange(of: currency) { _, _ in formatAmountText() }
                    }
                    TextField(L("fam_tx_title"), text: $title)
                } header: {
                    Text(L("fam_tx_amount"))
                }
                .disabled(readOnly)

                Section(L("fam_tx_category")) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 12) {
                        ForEach(categories) { category in
                            let selected = category.id == categoryId
                            Button { categoryId = category.id } label: {
                                VStack(spacing: 6) {
                                    CategoryIcon(symbol: category.symbol, color: category.color, size: 44)
                                        .overlay(Circle().stroke(selected ? category.color : .clear, lineWidth: 2))
                                    Text(category.label)
                                        .font(.system(size: 10, weight: selected ? .bold : .regular))
                                        .foregroundStyle(selected ? GFColor.textPrimary : GFColor.textSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .disabled(readOnly)

                Section {
                    DatePicker(L("fam_tx_date"), selection: $date, displayedComponents: .date)
                    TextField(L("fam_tx_note"), text: $note, axis: .vertical)
                        .lineLimit(1...4)
                        .onChange(of: note) { _, value in
                            if value.count > 2000 { note = String(value.prefix(2000)) }
                        }
                }
                .disabled(readOnly)

                if onDelete != nil && !readOnly {
                    Section {
                        Button(L("fam_tx_delete"), role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(readOnly ? (existing?.item.title ?? "") : L(existing == nil ? "fam_tx_add" : "fam_tx_edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L(readOnly ? "kapat" : "vazgec")) { dismiss() }
                }
                if !readOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("kaydet"), action: save).bold().disabled(amount == nil)
                    }
                }
            }
            .alert(L("fam_tx_delete"), isPresented: $confirmDelete) {
                Button(L("sil"), role: .destructive) {
                    onDelete?()
                    dismiss()
                }
                Button(L("vazgec"), role: .cancel) {}
            } message: {
                Text(L("fam_tx_delete_confirm"))
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        currency = familyCurrency
        guard let item = existing?.item else { return }
        type = item.type == .INCOME ? .INCOME : .EXPENSE
        currency = AppCurrency.fromCode(item.currencyCode) ?? familyCurrency
        amountText = Money.moneyInputText(item.amount, currency: currency)
        title = item.title
        categoryId = FamilyModels.isBuiltInCategory(item.categoryId, type: type)
            ? item.categoryId
            : (type == .INCOME ? FamilyModels.fallbackIncomeCategory : FamilyModels.fallbackExpenseCategory)
        date = item.date
        note = item.note
    }

    private func save() {
        guard !readOnly, let amount else { return }
        let category = TransactionCategory.fromId(categoryId) ?? .fallback(for: type)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var item = existing?.item ?? TransactionItem(
            title: "", amount: 0, type: type, category: category, paymentMethod: .CASH,
            currencyCode: currency.code, accountId: FamilyModels.familyAccountId
        )
        item.title = trimmedTitle.isEmpty ? category.label : trimmedTitle
        item.amount = amount
        item.currencyCode = currency.code
        item.type = type
        item.category = category
        item.categoryId = category.id
        item.timestampMillis = date.millis
        item.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(FamilyModels.normalize(item))
        dismiss()
    }
}

// MARK: - Limitler

private struct FamilyLimitsTab: View {
    let repository: FamilyRepository
    let currency: AppCurrency
    let rates: ExchangeRates?

    @State private var editing: TransactionCategory?
    @State private var limitText = ""

    var body: some View {
        let summary = repository.periodSummary(rates: rates)
        let spentById = Dictionary(uniqueKeysWithValues: (summary?.categories ?? []).map { ($0.categoryId, $0.spent) })
        // Limitleri yalnızca yönetici değiştirir; diğer üyeler yalnızca görür (kilit ve açıklama).
        let canEdit = repository.canEditLimits
        List {
            Section {
                ForEach(FamilyModels.expenseCategoryIds.compactMap { TransactionCategory.fromId($0) }) { category in
                    let spent = spentById[category.id] ?? 0
                    let limit = repository.limits[category.id]
                    if canEdit {
                        Button {
                            limitText = limit.map { Money.inputText($0) } ?? ""
                            editing = category
                        } label: {
                            row(category, spent: spent, limit: limit)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(GFColor.card)
                    } else {
                        row(category, spent: spent, limit: limit)
                            .listRowBackground(GFColor.card)
                    }
                }
            } header: {
                if !canEdit {
                    Label(L("fam_limits_owner_only"), systemImage: "lock")
                        .font(.caption)
                        .foregroundStyle(GFColor.textSecondary)
                        .textCase(nil)
                }
            } footer: {
                Text(L("fam_limits_hint", currency.code))
            }
        }
        .scrollContentBackground(.hidden)
        .alert(editing.map { L("fam_limit_set_title", $0.label) } ?? "",
               isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField(L("fam_limit_amount"), text: $limitText)
                .keyboardType(.decimalPad)
            Button(L("kaydet")) { saveLimit() }
            Button(L("vazgec"), role: .cancel) { editing = nil }
        } message: {
            Text(L("fam_limits_hint", currency.code))
        }
    }

    private func row(_ category: TransactionCategory, spent: Double, limit: Double?) -> some View {
        let ratio = limit.flatMap { $0 > 0 ? spent / $0 : nil }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                CategoryIcon(symbol: category.symbol, color: category.color, size: 32)
                Text(category.label).font(.subheadline).foregroundStyle(GFColor.textPrimary).lineLimit(1)
                Spacer(minLength: 8)
                Text(limit.map {
                    L("fam_limit_of", Money.format(spent, currency: currency), Money.format($0, showDecimals: false, currency: currency))
                } ?? L("fam_limit_none"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(limit != nil ? GFColor.textPrimary : GFColor.textSecondary)
            }
            if ratio != nil { FamilyProgressBar(ratio: ratio) }
        }
        .contentShape(Rectangle())
    }

    private func saveLimit() {
        guard let category = editing else { return }
        guard repository.canEditLimits else {
            editing = nil
            return
        }
        var updated = repository.limits
        if let value = Money.parseInput(limitText).map({ Money.roundToCurrency($0, currency) }), value > 0 {
            updated[category.id] = value
        } else if limitText.trimmingCharacters(in: .whitespaces).isEmpty {
            updated.removeValue(forKey: category.id)
        } else {
            editing = nil
            return
        }
        repository.saveLimits(updated)
        editing = nil
    }
}

// MARK: - Üyeler

private struct FamilyMembersTab: View {
    let repository: FamilyRepository
    let household: FamilyModels.Household
    let currency: AppCurrency
    let busy: Bool
    /// Ayarlar'da seçilen profil fotoğrafı; yalnızca kullanıcının kendi satırında gösterilir.
    let myPhoto: UIImage?
    /// Kullanıcının tercihleri: dışarıya paylaşım izni ve bağlı Drive hesabı buradan okunur.
    let prefs: UserDefaults
    let profileEmail: String
    let run: (@escaping @MainActor () async throws -> Void) -> Void

    /// Dışarıya paylaşım hedefi; onay penceresinde kullanıcıya gösterilir.
    private enum ShareTarget: Identifiable {
        case drive, apps
        var id: Self { self }
    }

    private enum Confirm: Identifiable {
        case makeAdmin(String), remove(String), leave, delete

        var id: String {
            switch self {
            case .makeAdmin(let uid): return "admin_\(uid)"
            case .remove(let uid): return "remove_\(uid)"
            case .leave: return "leave"
            case .delete: return "delete"
            }
        }
    }

    @State private var invite: FamilyModels.Invite?
    @State private var confirm: Confirm?
    @State private var renaming = false
    @State private var newName = ""
    /// Dışa aktarılan CSV dosyası (paylaşım sayfasıyla açılır).
    @State private var exportFile: ShareFile?
    @State private var exportFailed = false
    /// Telefona kaydetme (Dosyalar uygulaması): onay istenmez.
    @State private var savingDocument: CsvDocument?
    /// Onay bekleyen dışarıya paylaşım.
    @State private var pendingShare: ShareTarget?
    @State private var shareBlocked = false
    @State private var driveBusy = false
    @State private var exportInfo: String?

    private var myUid: String { repository.uid }
    private var iAmOwner: Bool { household.isOwner(myUid) }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                memberList
                periodCard
                inviteCard
                exportCard
                dangerCard
            }
            .padding(16)
        }
        .sheet(item: $exportFile) { file in
            ActivityView(items: [file.url]).ignoresSafeArea()
        }
        .fileExporter(isPresented: Binding(get: { savingDocument != nil }, set: { if !$0 { savingDocument = nil } }),
                      document: savingDocument, contentType: .commaSeparatedText,
                      defaultFilename: FamilyModels.csvFileName()) { result in
            switch result {
            case .success: exportFailed = false; exportInfo = L("ios_fam_device_saved")
            case .failure(let error):
                // Kullanıcı vazgeçtiyse sessiz kalınır.
                if (error as NSError).code != NSUserCancelledError { exportFailed = true }
            }
            savingDocument = nil
        }
        // Dışarıya paylaşım onayı: ne gönderileceği ve nereye gideceği açıkça yazılır.
        .alert(L("ios_fam_share_confirm_title"), isPresented: Binding(get: { pendingShare != nil }, set: { if !$0 { pendingShare = nil } }),
               presenting: pendingShare) { target in
            Button(L("ios_fam_share_continue")) { share(to: target) }
            Button(L("vazgec"), role: .cancel) {}
        } message: { target in
            Text(L("ios_fam_share_confirm_msg") + "\n\n" + L("ios_fam_share_target_label", targetDescription(target))
                 + "\n\n" + L("ios_fam_share_confirm_question"))
        }
        .alert(L("ios_fam_share_off_title"), isPresented: $shareBlocked) {
            Button(L("tamam"), role: .cancel) {}
        } message: {
            Text(L("ios_fam_share_off_msg"))
        }
        .alert(L("fam_rename"), isPresented: $renaming) {
            TextField(L("fam_name_label"), text: $newName)
            Button(L("kaydet")) {
                let name = newName
                run { try await repository.rename(name) }
            }
            Button(L("vazgec"), role: .cancel) {}
        }
        .alert(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { item in
            Button(confirmTitle, role: .destructive) { perform(item) }
            // Ayrılma ya da silmeden önce: aile kayıtları yedeğe girmediği için önce dışa aktarmayı teklif eder.
            if offersExport(item) {
                Button(L("fam_export_first")) { exportAfterAlert() }
            }
            Button(L("vazgec"), role: .cancel) {}
        } message: { item in
            Text(offersExport(item) ? confirmMessage(item) + "\n\n" + L("fam_export_hint") : confirmMessage(item))
        }
    }

    private var header: some View {
        GFCard {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(household.name).font(.headline).foregroundStyle(GFColor.textPrimary).lineLimit(1)
                    Text(L("fam_members_count", household.memberUids.count, FamilyModels.maxMembers) + " · \(currency.symbol) \(currency.code)")
                        .font(.caption)
                        .foregroundStyle(GFColor.textSecondary)
                }
                Spacer()
                Button {
                    newName = household.name
                    renaming = true
                } label: {
                    Image(systemName: "pencil").foregroundStyle(GFColor.accent)
                }
                .disabled(busy)
                .accessibilityLabel(L("fam_rename"))
            }
        }
    }

    private var memberList: some View {
        GFCard {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(household.memberUids, id: \.self) { uid in
                    memberRow(uid)
                }
            }
        }
    }

    private func memberRow(_ uid: String) -> some View {
        let name = repository.memberDisplayName(uid)
        return HStack(spacing: 10) {
            if uid == myUid, let myPhoto {
                // Kendi satırında baş harf yerine profil fotoğrafı.
                Image(uiImage: myPhoto)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 34, height: 34)
                    .clipShape(Circle())
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(.subheadline.bold())
                    .foregroundStyle(GFColor.onAccent)
                    .frame(width: 34, height: 34)
                    .background(FamilyColors.accent, in: Circle())
            }
            Text(uid == myUid ? L("fam_you_suffix", name) : name)
                .font(.subheadline)
                .foregroundStyle(GFColor.textPrimary)
                .lineLimit(1)
            if household.isOwner(uid) {
                Text(L("fam_admin_badge"))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(GFColor.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(GFColor.accent.opacity(0.15), in: Capsule())
            }
            Spacer(minLength: 4)
            if iAmOwner && uid != myUid {
                Menu {
                    Button { confirm = .makeAdmin(uid) } label: { Label(L("fam_make_admin"), systemImage: "star") }
                    Button(role: .destructive) { confirm = .remove(uid) } label: {
                        Label(L("fam_remove_member"), systemImage: "person.fill.xmark")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").foregroundStyle(GFColor.textSecondary)
                }
                .disabled(busy)
            }
        }
    }

    /// Ailenin ortak dönem başlangıç günü: yönetici 1-28 arasından seçer, diğer üyeler yalnızca görür.
    private var periodCard: some View {
        let day = repository.periodStartDay
        return GFCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    FamilySectionTitle(text: L("fam_period_start"))
                    Spacer(minLength: 8)
                    if iAmOwner {
                        Menu {
                            ForEach(1...28, id: \.self) { option in
                                Button(L("ayin_gunu", option)) {
                                    guard option != day else { return }
                                    run { try await repository.updatePeriodStartDay(option) }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(L("ayin_gunu", day)).font(.subheadline.weight(.semibold))
                                Image(systemName: "chevron.up.chevron.down").font(.caption)
                            }
                            .foregroundStyle(GFColor.accent)
                        }
                        .disabled(busy)
                    } else {
                        Text(L("ayin_gunu", day))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(GFColor.textPrimary)
                    }
                }
                Text(L("fam_period_start_hint")).font(.footnote).foregroundStyle(GFColor.textSecondary)
            }
        }
    }

    private var inviteCard: some View {
        GFCard {
            VStack(alignment: .leading, spacing: 10) {
                FamilySectionTitle(text: L("fam_invite_title"))
                Text(L("fam_invite_text")).font(.footnote).foregroundStyle(GFColor.textSecondary)
                if household.isFull {
                    Text(L("fam_invite_full")).font(.footnote).foregroundStyle(GFColor.orange)
                } else {
                    if let invite {
                        Text(invite.code)
                            .font(.system(size: 30, weight: .heavy, design: .monospaced))
                            .tracking(6)
                            .foregroundStyle(GFColor.textPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity)
                        Text(L("fam_invite_valid_until", Date(millis: invite.expiresAt)
                            .formatted(.dateTime.day().month(.wide).year().locale(L10n.locale))))
                            .font(.caption)
                            .foregroundStyle(GFColor.textSecondary)
                            .frame(maxWidth: .infinity)
                        ShareLink(item: L("fam_invite_share_message", household.name, invite.code)) {
                            Label(L("fam_invite_share"), systemImage: "square.and.arrow.up")
                                .bold()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .foregroundStyle(GFColor.onAccent)
                                .background(GFColor.accent, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        run {
                            let created = try await repository.createInvite()
                            invite = created
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView().tint(GFColor.accent) } else { Text(L("fam_invite_create")).bold() }
                            Spacer()
                        }
                        .padding(.vertical, 10)
                        .foregroundStyle(GFColor.accent)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(GFColor.accent, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
            }
        }
    }

    /// Aile kayıtlarını paylaşma: her üye kendi kopyasını telefona kaydedebilir (onaysız) ya da Ayarlar → Gizlilik'teki
    /// izin açıksa ve her seferinde onaylarsa Google Drive'a / başka bir uygulamaya gönderebilir.
    private var exportCard: some View {
        GFCard {
            VStack(alignment: .leading, spacing: 10) {
                FamilySectionTitle(text: L("fam_export"))
                Text(L("fam_export_hint")).font(.footnote).foregroundStyle(GFColor.textSecondary)
                exportButton(L("ios_fam_save_device"), symbol: "square.and.arrow.down") { saveToDevice() }
                HStack(spacing: 10) {
                    exportButton(L("ios_fam_share_drive"), symbol: "externaldrive.badge.icloud", busy: driveBusy) { requestShare(.drive) }
                    exportButton(L("ios_fam_share_apps"), symbol: "square.and.arrow.up") { requestShare(.apps) }
                }
                if !externalShareAllowed {
                    Label(L("ios_fam_share_off_note"), systemImage: "lock")
                        .font(.caption).foregroundStyle(GFColor.textSecondary)
                }
                if exportFailed {
                    Text(L("csv_olusturulamadi")).font(.footnote).foregroundStyle(GFColor.red)
                } else if let exportInfo {
                    Text(exportInfo).font(.footnote).foregroundStyle(GFColor.textSecondary)
                }
            }
        }
    }

    private func exportButton(_ title: String, symbol: String, busy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy { ProgressView().controlSize(.small).tint(GFColor.accent) } else { Image(systemName: symbol) }
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .foregroundStyle(GFColor.accent)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(GFColor.accent, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(driveBusy)
    }

    private var dangerCard: some View {
        GFCard {
            VStack(alignment: .leading, spacing: 12) {
                Button { confirm = .leave } label: {
                    Label(L("fam_leave"), systemImage: "rectangle.portrait.and.arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(GFColor.orange)
                }
                .buttonStyle(.plain)
                .disabled(busy)
                if iAmOwner {
                    Button { confirm = .delete } label: {
                        Label(L("fam_delete"), systemImage: "trash")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(GFColor.red)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
            }
        }
    }

    private var confirmTitle: String {
        switch confirm {
        case .some(.makeAdmin): return L("fam_make_admin")
        case .some(.remove): return L("fam_remove_member")
        case .some(.leave): return L("fam_leave")
        case .some(.delete): return L("fam_delete")
        case .none: return ""
        }
    }

    private func confirmMessage(_ item: Confirm) -> String {
        switch item {
        case .makeAdmin(let uid): return L("fam_make_admin_confirm", repository.memberDisplayName(uid))
        case .remove(let uid): return L("fam_remove_confirm", repository.memberDisplayName(uid))
        case .leave:
            guard let successor = household.successor(for: myUid) else { return L("fam_leave_confirm_last") }
            return iAmOwner ? L("fam_leave_confirm_admin", repository.memberDisplayName(successor)) : L("fam_leave_confirm")
        case .delete: return L("fam_delete_confirm")
        }
    }

    private func offersExport(_ item: Confirm) -> Bool {
        switch item {
        case .leave, .delete: return !repository.transactions.isEmpty
        case .makeAdmin, .remove: return false
        }
    }

    private var externalShareAllowed: Bool { prefs.bool(forKey: FamilyRepository.externalShareKey) }

    /// CSV içeriği (Excel için UTF-8 BOM). Kayıt yoksa yalnızca başlık satırı yazılır.
    private func csvContent() -> String {
        "\u{FEFF}" + FamilyModels.csv(household: household, transactions: repository.transactions)
    }

    /// Telefona (Dosyalar) kaydetme: dosya cihazda kaldığı için onay istenmez.
    private func saveToDevice() {
        exportInfo = nil
        exportFailed = false
        savingDocument = CsvDocument(text: csvContent())
    }

    /// Dışarıya paylaşım: izin kapalıysa yalnızca nasıl açılacağı anlatılır, açıksa önce onay sorulur.
    private func requestShare(_ target: ShareTarget) {
        exportInfo = nil
        guard externalShareAllowed else {
            shareBlocked = true
            return
        }
        pendingShare = target
    }

    private func targetDescription(_ target: ShareTarget) -> String {
        switch target {
        case .drive:
            if let email = DriveBackup.connectedEmail(prefs) { return L("ios_fam_share_target_drive_account", email) }
            return L("ios_fam_share_target_drive_new")
        case .apps:
            return L("ios_fam_share_target_apps")
        }
    }

    /// Yalnızca onay penceresinden çağrılır; izin bu arada kapatıldıysa yine paylaşılmaz.
    private func share(to target: ShareTarget) {
        guard externalShareAllowed else { shareBlocked = true; return }
        switch target {
        case .apps:
            // Pencere kapanınca paylaşım sayfası açılır (aynı anda iki sunum olmasın diye kısa bekleme).
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                shareWithApps()
            }
        case .drive:
            uploadToDrive()
        }
    }

    /// CSV'yi geçici dosyaya yazıp paylaşım sayfasını açar.
    private func shareWithApps() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(FamilyModels.csvFileName())
        do {
            try csvContent().write(to: url, atomically: true, encoding: .utf8)
            exportFailed = false
            exportFile = ShareFile(url: url)
        } catch {
            exportFailed = true
        }
    }

    private func uploadToDrive() {
        let content = csvContent()
        let hint = profileEmail.isEmpty ? nil : profileEmail
        driveBusy = true
        exportFailed = false
        Task { @MainActor in
            defer { driveBusy = false }
            do {
                _ = try await DriveBackup.uploadCsv(prefs: prefs, hint: hint, fileName: FamilyModels.csvFileName(), content: content)
                exportInfo = L("ios_fam_drive_saved")
            } catch let error where DriveBackup.isCancelled(error) {
                // Kullanıcı Google penceresini kapattı.
            } catch {
                exportInfo = DriveBackup.isNetworkError(error) ? L("drive_ag_hatasi") : L("drive_baglanti_hatasi")
            }
        }
    }

    /// Ayrılma/silme onayından: kendi kopyasını telefona kaydetmeyi açar (pencere kapandıktan sonra).
    private func exportAfterAlert() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            saveToDevice()
        }
    }

    private func perform(_ item: Confirm) {
        switch item {
        case .makeAdmin(let uid): run { try await repository.transferAdmin(to: uid) }
        case .remove(let uid): run { try await repository.removeMember(uid) }
        case .leave: run { try await repository.leave() }
        case .delete: run { try await repository.deleteHousehold() }
        }
    }
}

/// Telefona kaydedilecek aile CSV'si (`fileExporter` için).
private struct CsvDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        text = configuration.file.regularFileContents.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
