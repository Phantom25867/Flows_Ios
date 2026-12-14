import SwiftUI

/// İşlemler: dönem gezgini, aylık özet, arama, filtreler ve güne göre gruplu liste
/// (Android `IslemlerContent`).
struct TransactionsView: View {
    let store: FinanceStore
    let onEdit: (TransactionItem) -> Void

    enum QuickFilter: CaseIterable {
        case all, income, expense, aiScanned, recurring

        var label: String {
            switch self {
            case .all: return L("tumu")
            case .income: return L("gelirler")
            case .expense: return L("giderler")
            case .aiScanned: return L("ai_fisli")
            case .recurring: return L("sabit_tekrarlayan")
            }
        }
    }

    @State private var period = BudgetPeriod.current
    @State private var query = ""
    @State private var filter: QuickFilter = .all
    @State private var categoryFilter: TransactionCategory?
    @State private var selection = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var pendingDelete: Set<String>?

    var body: some View {
        let monthItems = store.displayTransactions.filter { BudgetPeriod.yearMonth(of: $0.timestampMillis) == period }
        let filtered = apply(monthItems)
        let groups = Dictionary(grouping: filtered) { BudgetPeriod.startOfDay($0.timestampMillis) }
            .sorted { $0.key > $1.key }

        List(selection: $selection) {
            Section {
                MonthNavigator(period: $period)
                SummaryCard(items: monthItems)
                filters
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .selectionDisabled()

            if filtered.isEmpty {
                EmptyState(hasFilters: !query.isEmpty || filter != .all || categoryFilter != nil, isMonthEmpty: monthItems.isEmpty) {
                    query = ""
                    filter = .all
                    categoryFilter = nil
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .selectionDisabled()
            }

            ForEach(groups, id: \.key) { day, items in
                Section {
                    ForEach(items.sorted { $0.timestampMillis > $1.timestampMillis }) { item in
                        TransactionRow(item: item, store: store)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if editMode.isEditing {
                                    if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
                                } else {
                                    onEdit(store.original(of: item))
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    pendingDelete = [item.id]
                                } label: {
                                    Label(L("sil"), systemImage: "trash")
                                }
                            }
                            .listRowBackground(GFColor.card)
                            .tag(item.id)
                    }
                } header: {
                    DayHeader(dayStart: day, items: items)
                }
            }

            Color.clear.frame(height: 80)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .selectionDisabled()
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(GFColor.background.ignoresSafeArea())
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: L("aciklama_kategori_veya_not"))
        .environment(\.editMode, $editMode)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(editMode.isEditing ? L("secimi_iptal_et") : L("toplu_sil")) {
                    withAnimation {
                        editMode = editMode.isEditing ? .inactive : .active
                        selection.removeAll()
                    }
                }
                .font(.footnote.weight(.semibold))
            }
        }
        .safeAreaInset(edge: .bottom) {
            if editMode.isEditing && !selection.isEmpty {
                HStack {
                    Text(LP("islem_secildi", selection.count)).font(.subheadline.weight(.semibold))
                    Spacer()
                    Button(role: .destructive) {
                        pendingDelete = selection
                    } label: {
                        Label(L("sil"), systemImage: "trash").font(.subheadline.weight(.bold))
                    }
                }
                .padding()
                .background(.ultraThinMaterial)
            }
        }
        .confirmationDialog(
            L("silme_islemini_onayliyor_musunuz"),
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button(L("sil"), role: .destructive) {
                if let ids = pendingDelete {
                    withAnimation { store.delete(ids: ids) }
                    selection.subtract(ids)
                    if selection.isEmpty { editMode = .inactive }
                }
                pendingDelete = nil
            }
            Button(L("vazgec"), role: .cancel) { pendingDelete = nil }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button(L("tum_kategoriler")) { categoryFilter = nil }
                    Section(L("giderler")) {
                        ForEach(TransactionCategory.selectable(for: .EXPENSE)) { category in
                            Button { categoryFilter = category } label: { Label(category.label, systemImage: category.symbol) }
                        }
                    }
                    Section(L("gelirler")) {
                        ForEach(TransactionCategory.selectable(for: .INCOME)) { category in
                            Button { categoryFilter = category } label: { Label(category.label, systemImage: category.symbol) }
                        }
                    }
                } label: {
                    chip(categoryFilter?.label ?? L("kategori_filtresi"), selected: categoryFilter != nil, icon: "line.3.horizontal.decrease")
                }
                ForEach(QuickFilter.allCases, id: \.self) { option in
                    Button {
                        filter = option
                    } label: {
                        chip(option.label, selected: filter == option)
                    }
                }
            }
        }
    }

    private func chip(_ text: String, selected: Bool, icon: String? = nil) -> some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .foregroundStyle(selected ? .black : GFColor.textMuted)
        .background(selected ? GFColor.green : GFColor.card, in: Capsule())
    }

    private func apply(_ items: [TransactionItem]) -> [TransactionItem] {
        let key = query.searchKey
        return items.filter { item in
            switch filter {
            case .all: break
            case .income: if item.type != .INCOME { return false }
            case .expense: if item.type != .EXPENSE { return false }
            case .aiScanned: if !item.isAiScanned { return false }
            case .recurring: if !item.isRecurring { return false }
            }
            if let categoryFilter, item.category != categoryFilter { return false }
            guard !key.isEmpty else { return true }
            let haystack = [item.title, item.note, item.category.label, store.subCategoryName(item.subCategoryId) ?? ""]
                .joined(separator: " ").searchKey
            return haystack.contains(key)
        }
    }
}

private struct MonthNavigator: View {
    @Binding var period: YearMonth

    var body: some View {
        HStack {
            Button {
                period = period.shifted(by: -1)
            } label: {
                Image(systemName: "chevron.left").frame(width: 36, height: 36)
            }
            .accessibilityLabel(L("onceki_ay"))
            Spacer()
            VStack(spacing: 2) {
                Text(BudgetPeriod.title(period)).font(.headline).foregroundStyle(.white)
                if let range = BudgetPeriod.rangeText(period) {
                    Text(range).font(.caption2).foregroundStyle(GFColor.textSecondary)
                }
            }
            Spacer()
            Button {
                period = period.shifted(by: 1)
            } label: {
                Image(systemName: "chevron.right").frame(width: 36, height: 36)
            }
            .accessibilityLabel(L("sonraki_ay"))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(GFColor.textMuted)
    }
}

private struct SummaryCard: View {
    let items: [TransactionItem]

    var body: some View {
        let income = items.filter { $0.type == .INCOME }.reduce(0) { $0 + $1.amount }
        let expense = items.filter { $0.type == .EXPENSE }.reduce(0) { $0 + $1.amount }
        let net = income - expense
        GFCard {
            VStack(spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("gelir")).font(.caption).foregroundStyle(GFColor.textSecondary)
                        Text(Money.format(income)).font(.headline).foregroundStyle(GFColor.green)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(L("gider")).font(.caption).foregroundStyle(GFColor.textSecondary)
                        Text(Money.format(expense)).font(.headline).foregroundStyle(GFColor.red)
                    }
                }
                Divider().overlay(GFColor.divider)
                HStack {
                    Text(L("net_akis")).font(.caption2).foregroundStyle(GFColor.textSecondary)
                    Spacer()
                    Text(Money.net(net)).font(.subheadline.bold()).foregroundStyle(net >= 0 ? GFColor.green : GFColor.red)
                }
            }
        }
    }
}

private struct DayHeader: View {
    let dayStart: Int64
    let items: [TransactionItem]

    var body: some View {
        let (primary, secondary) = Self.labels(dayStart)
        let net = items.reduce(0.0) { sum, item in
            switch item.type {
            case .INCOME: return sum + item.amount
            case .EXPENSE: return sum - item.amount
            case .TRANSFER: return sum
            }
        }
        HStack(alignment: .firstTextBaseline) {
            Text(primary).font(.subheadline.bold()).foregroundStyle(.white)
            Text(secondary).font(.caption).foregroundStyle(GFColor.textSecondary)
            Spacer()
            Text(Money.net(net)).font(.caption.weight(.semibold)).foregroundStyle(net >= 0 ? GFColor.green : GFColor.red)
        }
        .textCase(nil)
    }

    static func labels(_ dayStart: Int64) -> (String, String) {
        let cal = BudgetPeriod.calendar
        let day = Date(millis: dayStart)
        let locale = L10n.locale
        func format(_ template: String) -> String {
            let f = DateFormatter()
            f.locale = locale
            f.setLocalizedDateFormatFromTemplate(template)
            return f.string(from: day)
        }
        if cal.isDateInToday(day) { return (L("bugun"), format("dMMMEEEE")) }
        if cal.isDateInYesterday(day) { return (L("dun"), format("dMMMEEEE")) }
        let weekday = format("EEEE")
        return (format("dMMM"), weekday.prefix(1).uppercased(with: locale) + weekday.dropFirst())
    }
}

struct TransactionRow: View {
    let item: TransactionItem
    let store: FinanceStore

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(symbol: store.subCategoryIcon(item.subCategoryId).map(MaterialSymbol.sf) ?? item.category.symbol,
                         color: item.category.color)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.type == .TRANSFER ? store.transferRoute(item) : item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(store.subCategoryName(item.subCategoryId) ?? item.category.label)
                    if item.isRecurring { Image(systemName: "repeat") }
                    if item.isAiScanned { Image(systemName: "sparkles") }
                    if !item.note.isEmpty { Image(systemName: "note.text") }
                }
                .font(.caption)
                .foregroundStyle(GFColor.textSecondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(Money.signedOriginal(item))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(GFColor.amount(item.type))
                if item.originalAmount != nil {
                    Text("≈ " + Money.format(item.amount)).font(.caption2).foregroundStyle(GFColor.textSecondary)
                } else {
                    Text(item.date, format: .dateTime.hour().minute()).font(.caption2).foregroundStyle(GFColor.textSecondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct EmptyState: View {
    let hasFilters: Bool
    let isMonthEmpty: Bool
    let onClear: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: hasFilters ? "line.3.horizontal.decrease.circle" : "tray")
                .font(.system(size: 36))
                .foregroundStyle(GFColor.textSecondary)
            Text(hasFilters && !isMonthEmpty ? L("filtreye_uygun_islem_bulunamadi") : L("bu_donemde_henuz_islem"))
                .font(.headline)
                .foregroundStyle(.white)
            Text(hasFilters && !isMonthEmpty ? L("arama_kelimesini_veya_secili") : L("ios_add_hint"))
                .font(.caption)
                .foregroundStyle(GFColor.textSecondary)
                .multilineTextAlignment(.center)
            if hasFilters && !isMonthEmpty {
                Button(L("filtreleri_temizle"), action: onClear)
                    .buttonStyle(.borderedProminent)
                    .tint(GFColor.green)
                    .foregroundStyle(.black)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}
