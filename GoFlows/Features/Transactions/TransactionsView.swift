import SwiftUI
import UIKit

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
                searchBar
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
                            // Android'deki gibi uzun basınca toplu seçim başlar.
                            .onLongPressGesture {
                                guard !editMode.isEditing else { return }
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                withAnimation {
                                    editMode = .active
                                    selection = [item.id]
                                }
                            }
                            // Android'deki gibi sağa kaydırınca kayıt bugüne tekrarlanır.
                            .swipeActions(edge: .leading) {
                                Button {
                                    store.repeatToday(item)
                                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                                } label: {
                                    Label(L("tekrarla"), systemImage: "arrow.clockwise")
                                }
                                .tint(GFColor.accent)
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
        .environment(\.editMode, $editMode)
        .onChange(of: selection) { _, newValue in
            if newValue.isEmpty && editMode.isEditing { withAnimation { editMode = .inactive } }
        }
        // Seçim çubuğu (Android `SelectionActionBar`): kapat, seçili sayı, toplu sil.
        .safeAreaInset(edge: .top) {
            if editMode.isEditing && !selection.isEmpty {
                HStack(spacing: 6) {
                    Button {
                        withAnimation {
                            selection.removeAll()
                            editMode = .inactive
                        }
                    } label: {
                        Image(systemName: "xmark").font(.body.weight(.semibold))
                            .foregroundStyle(GFColor.textPrimary)
                            .frame(width: 40, height: 40)
                    }
                    .accessibilityLabel(L("secimi_iptal_et"))
                    Text(LP("islem_secildi", selection.count))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(GFColor.textPrimary)
                    Spacer()
                    Button {
                        pendingDelete = selection
                    } label: {
                        Label(L("toplu_sil"), systemImage: "trash")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(GFColor.red)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(GFColor.red.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(GFColor.cardActive, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(GFColor.accent.opacity(0.45)))
                .padding(.horizontal, 16)
                .padding(.top, 8)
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
                if let categoryFilter {
                    Button {
                        self.categoryFilter = nil
                    } label: {
                        chip(categoryFilter.label, selected: true, icon: "xmark")
                    }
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

    /// Arama kutusu ve yanında kategori filtresi düğmesi (Android `TransactionSearchBar`).
    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(GFColor.textSecondary)
                TextField(L("aciklama_kategori_veya_not"), text: $query)
                    .font(.system(size: 14))
                    .foregroundStyle(GFColor.textPrimary)
                    .tint(GFColor.accent)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark").foregroundStyle(GFColor.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("temizle"))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 52)
            .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(GFColor.divider))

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
                let active = categoryFilter != nil
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(active ? GFColor.accent : GFColor.textPrimary)
                    .frame(width: 52, height: 52)
                    .background(active ? GFColor.cardActive : GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(active ? GFColor.accent : GFColor.divider))
            }
            .accessibilityLabel(L("kategori_filtresi"))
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
        .foregroundStyle(selected ? GFColor.onAccent : GFColor.textMuted)
        .background(selected ? GFColor.accent : GFColor.card, in: Capsule())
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
            let haystack = [item.title, item.note, store.categoryDisplay(for: item).label, store.subCategoryName(item.subCategoryId) ?? ""]
                .joined(separator: " ").searchKey
            return haystack.contains(key)
        }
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
            Text(primary).font(.subheadline.bold()).foregroundStyle(GFColor.textPrimary)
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
            let display = store.categoryDisplay(for: item)
            CategoryIcon(symbol: store.subCategoryIcon(item.subCategoryId).map(MaterialSymbol.sf) ?? display.symbol,
                         color: display.color)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.type == .TRANSFER ? store.transferRoute(item) : item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GFColor.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(store.subCategoryName(item.subCategoryId) ?? display.label)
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
                .foregroundStyle(GFColor.textPrimary)
            Text(hasFilters && !isMonthEmpty ? L("arama_kelimesini_veya_secili") : L("ios_add_hint"))
                .font(.caption)
                .foregroundStyle(GFColor.textSecondary)
                .multilineTextAlignment(.center)
            if hasFilters && !isMonthEmpty {
                Button(L("filtreleri_temizle"), action: onClear)
                    .buttonStyle(.borderedProminent)
                    .tint(GFColor.accent)
                    .foregroundStyle(GFColor.onAccent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}
