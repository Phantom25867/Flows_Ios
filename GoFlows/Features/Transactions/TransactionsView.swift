import SwiftUI
import UIKit

/// İşlemler: dönem gezgini, aylık özet, arama, filtreler ve güne göre gruplu liste
/// (Android `IslemlerContent`). Silme onay sormaz; alttaki "Geri Al" ile geri alınır.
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

        /// Gelir ve gider seçiliyken çip yeşil / kırmızı olur.
        var typeColor: Color? {
            switch self {
            case .income: return GFColor.green
            case .expense: return GFColor.red
            default: return nil
            }
        }
    }

    @State private var period = BudgetPeriod.current
    @State private var query = ""
    @State private var filter: QuickFilter = .all
    /// Kategori filtresi: yerleşik ya da özel kategorinin kimliği.
    @State private var categoryFilter: String?
    @State private var selection = Set<String>()
    @State private var showCategoryFilter = false

    private var selecting: Bool { !selection.isEmpty }

    var body: some View {
        let monthItems = store.displayTransactions.filter { BudgetPeriod.yearMonth(of: $0.timestampMillis) == period }
        let filtered = apply(monthItems)
        let groups = Dictionary(grouping: filtered) { BudgetPeriod.startOfDay($0.timestampMillis) }
            .sorted { $0.key > $1.key }

        List {
            Group {
                if selecting { selectionBar } else { MonthNavigator(period: $period) }
                SummaryCard(items: monthItems)
                VStack(spacing: 10) {
                    searchBar
                    filters
                }

                if filtered.isEmpty {
                    EmptyState(hasFilters: hasFilters, onClear: clearFilters)
                }

                ForEach(groups, id: \.key) { day, items in
                    DayHeader(dayStart: day, items: items)
                    ForEach(items.sorted { $0.timestampMillis > $1.timestampMillis }) { item in
                        row(item)
                    }
                }

                Color.clear.frame(height: 80)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 1)
        .scrollContentBackground(.hidden)
        .background(GFColor.background.ignoresSafeArea())
        // Filtre ya da dönem değişince seçim temizlenir: görünmeyen kayıtlar yanlışlıkla silinmesin.
        .onChange(of: SelectionScope(period: period, query: query, filter: filter, category: categoryFilter)) { _, _ in
            selection.removeAll()
        }
        .onChange(of: store.settings.budgetStartDay) { _, _ in period = BudgetPeriod.current }
        .sheet(isPresented: $showCategoryFilter) {
            CategoryFilterSheet(store: store, selectedId: categoryFilter) { categoryFilter = $0 }
        }
    }

    private struct SelectionScope: Equatable {
        let period: YearMonth
        let query: String
        let filter: QuickFilter
        let category: String?
    }

    private var hasFilters: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty || filter != .all || categoryFilter != nil
    }

    private func clearFilters() {
        query = ""
        filter = .all
        categoryFilter = nil
    }

    private func toggle(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    /// Satır: dokununca düzenler (seçim modunda seçer), uzun basınca seçim başlar, sola kaydırınca silinir,
    /// sağa kaydırınca bugüne tekrarlanır.
    private func row(_ item: TransactionItem) -> some View {
        TransactionRow(item: item, store: store, isSelected: selection.contains(item.id))
            .contentShape(Rectangle())
            .onTapGesture {
                if selecting { toggle(item.id) } else { onEdit(store.original(of: item)) }
            }
            .onLongPressGesture {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                withAnimation { toggle(item.id) }
            }
            .swipeActions(edge: .leading) {
                if !selecting {
                    Button {
                        store.repeatToday(item)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } label: {
                        Label(L("tekrarla"), systemImage: "doc.on.doc")
                    }
                    .tint(GFColor.accent)
                }
            }
            .swipeActions(edge: .trailing) {
                if !selecting {
                    Button(role: .destructive) {
                        withAnimation { store.deleteWithUndo(ids: [item.id]) }
                    } label: {
                        Label(L("sil"), systemImage: "trash")
                    }
                }
            }
    }

    /// Seçim çubuğu (Android `MultiSelectActionBar`): kapat, seçili sayı, toplu sil.
    private var selectionBar: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation { selection.removeAll() }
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
                let ids = selection
                withAnimation {
                    store.deleteWithUndo(ids: ids)
                    selection.removeAll()
                }
            } label: {
                Label(L("toplu_sil"), systemImage: "trash")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(GFColor.red)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(GFColor.red.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(GFColor.cardActive, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(GFColor.accent.opacity(0.45)))
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(QuickFilter.allCases, id: \.self) { option in
                    Button { filter = option } label: { filterChip(option) }
                }
                if let categoryFilter {
                    Button { self.categoryFilter = nil } label: { categoryChip(categoryFilter) }
                        .accessibilityHint(L("kategoriyi_kaldir"))
                }
            }
            .buttonStyle(.borderless)
            .padding(.vertical, 1)
        }
    }

    private func filterChip(_ option: QuickFilter) -> some View {
        let selected = filter == option
        let background: Color = selected ? (option.typeColor ?? GFColor.cardActive) : GFColor.card
        let border: Color = selected ? (option.typeColor ?? GFColor.accent.opacity(0.55)) : GFColor.divider
        let selectedText: Color = option.typeColor == nil ? GFColor.textPrimary : .white
        return Text(option.label)
            .font(.system(size: 12, weight: selected ? .bold : .medium))
            .foregroundStyle(selected ? selectedText : GFColor.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(background, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(border))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func categoryChip(_ id: String) -> some View {
        let custom = store.customCategory(id)
        let builtIn = TransactionCategory.fromId(id)
        let accent: Color = custom.map { Color(hex: $0.colorHex) } ?? builtIn?.color ?? GFColor.accent
        return HStack(spacing: 5) {
            Text(custom?.nameKey ?? builtIn?.label ?? "").font(.system(size: 12, weight: .semibold))
            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(GFColor.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(accent.opacity(0.5)))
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
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L("temizle"))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 52)
            .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(GFColor.divider))

            Button {
                showCategoryFilter = true
            } label: {
                let active = categoryFilter != nil
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(active ? GFColor.accent : GFColor.textPrimary)
                    .frame(width: 52, height: 52)
                    .background(active ? GFColor.cardActive : GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(active ? GFColor.accent : GFColor.divider))
                    // Kategori filtresi açıkken sağ üstte nokta (Android TransactionsScreen).
                    .overlay(alignment: .topTrailing) {
                        if active {
                            Circle().fill(GFColor.accent).frame(width: 9, height: 9).offset(x: -7, y: 7)
                        }
                    }
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L("kategori_filtresi"))
        }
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
            // Özel kategorideki kayıt arayüzde "Diğer"e düşer; "Diğer" filtresinde görünmez, kendi filtresinde görünür.
            if let categoryFilter {
                let itemCategory = store.customCategory(item.categoryId) != nil ? item.categoryId : item.category.id
                if itemCategory != categoryFilter { return false }
            }
            guard !key.isEmpty else { return true }
            return searchTexts(item).contains { $0.searchKey.contains(key) }
        }
    }

    /// Aranan metinler: başlık, kategori, not ve tutar ("1.250,5", "1250").
    private func searchTexts(_ item: TransactionItem) -> [String] {
        let whole = item.amount.isFinite && abs(item.amount) < 1e15 ? String(Int64(item.amount.rounded())) : ""
        return [store.displayTitle(item), item.note, store.categoryDisplay(for: item).label,
                store.subCategoryName(item.subCategoryId) ?? "", Money.inputText(item.amount), whole]
    }
}

/// "Kategoriye Göre Filtrele" (Android `CategoryPickerDialog`): "Tüm Kategoriler", yerleşik kategoriler (gider, sonra
/// gelir) ve kullanıcının eklediği kategoriler; her satırda kategorinin simgesi ve rengi, seçili satır renkli.
/// Dokununca seçip kapanır.
private struct CategoryFilterSheet: View {
    let store: FinanceStore
    let selectedId: String?
    let onSelect: (String?) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    row(id: nil, label: L("tum_kategoriler"), symbol: nil, color: GFColor.accent)
                    ForEach(TransactionCategory.allCases.filter { $0 != .TRANSFER }) { category in
                        row(id: category.id, label: category.label, symbol: category.symbol, color: category.color)
                    }
                    ForEach(store.customCategories, id: \.id) { custom in
                        row(id: custom.id, label: custom.nameKey, symbol: MaterialSymbol.sf(custom.iconName),
                            color: Color(hex: custom.colorHex))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .background(GFColor.card.ignoresSafeArea())
            .navigationTitle(L("kategoriye_gore_filtrele"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("kapat")) { dismiss() }
                        .bold()
                        .tint(GFColor.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func row(id: String?, label: String, symbol: String?, color: Color) -> some View {
        let active = selectedId == id
        return Button {
            onSelect(id)
            dismiss()
        } label: {
            HStack(spacing: 10) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 17))
                        .foregroundStyle(color)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                }
                Text(label)
                    .font(.system(size: 15, weight: id == nil ? .semibold : .medium))
                    .foregroundStyle(GFColor.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, id == nil ? 12 : 10)
            .background(active ? (id == nil ? GFColor.cardActive : color.opacity(0.22)) : GFColor.card,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Dönemin geliri, gideri, net akışı ve gelir/gider oran çubuğu (Android `MonthlyFlowSummaryCard`).
private struct SummaryCard: View {
    let items: [TransactionItem]

    var body: some View {
        let income = items.filter { $0.type == .INCOME }.reduce(0) { $0 + $1.amount }
        let expense = items.filter { $0.type == .EXPENSE }.reduce(0) { $0 + $1.amount }
        let net = income - expense
        let netColor: Color = net >= 0 ? GFColor.green : GFColor.red
        let ratio = income + expense == 0 ? 0.5 : income / max(income + expense, 1)
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                column(L("gelir"), symbol: "arrow.down", text: "+" + Money.format(income), color: GFColor.green, alignment: .leading)
                column(L("gider"), symbol: "arrow.up", text: "-" + Money.format(expense), color: GFColor.red, alignment: .center)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(L("net_akis")).font(.system(size: 10)).foregroundStyle(GFColor.textSecondary)
                    Text(Money.net(net)).font(.system(size: 14, weight: .heavy)).foregroundStyle(netColor)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(netColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(netColor.opacity(0.35)))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(GFColor.red.opacity(0.85))
                    Rectangle().fill(GFColor.green).frame(width: geo.size.width * min(max(ratio, 0), 1))
                }
            }
            .frame(height: 5)
            .clipShape(Capsule())
            .animation(.easeOut(duration: 0.32), value: ratio)
            .accessibilityHidden(true)
        }
        .padding(14)
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(GFColor.divider))
    }

    private func column(_ title: String, symbol: String, text: String, color: Color, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
                Text(title).font(.system(size: 12)).foregroundStyle(GFColor.textSecondary)
            }
            Text(text).font(.system(size: 15, weight: .heavy)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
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
        let color: Color = net > 0 ? GFColor.green.opacity(0.85) : (net < 0 ? GFColor.red.opacity(0.85) : GFColor.textSecondary)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(primary).font(.system(size: 14, weight: .bold)).foregroundStyle(GFColor.textPrimary)
            Text("• " + secondary).font(.system(size: 12)).foregroundStyle(GFColor.textSecondary)
            Spacer()
            Text(Money.net(net)).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
        }
        .padding(.horizontal, 2)
        .accessibilityAddTraits(.isHeader)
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
    var isSelected = false

    var body: some View {
        let display = store.categoryDisplay(for: item)
        HStack(spacing: 12) {
            Image(systemName: isSelected ? "checkmark" : display.symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(isSelected ? GFColor.onAccent : display.color)
                .frame(width: 44, height: 44)
                .background(isSelected ? GFColor.accent : display.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.type == .TRANSFER ? store.transferRoute(item) : store.displayTitle(item))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(GFColor.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(display.label + " • " + Self.time(item.date))
                    if item.isAiScanned {
                        Image(systemName: "sparkles").foregroundStyle(GFColor.accent).accessibilityLabel(L("ai_fatura_ile_eklendi"))
                    }
                    if item.isRecurring {
                        Image(systemName: "repeat").foregroundStyle(GFColor.blue).accessibilityLabel(L("sabit_islem"))
                    }
                    if !item.note.isEmpty {
                        Image(systemName: "note.text").accessibilityLabel(L("not_mevcut"))
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(GFColor.textSecondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                // Kayıt hangi para birimiyle girildiyse o tutar öne çıkar; ana birim karşılığı altta.
                Text(Money.signedOriginal(item))
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(GFColor.amount(item.type))
                    .lineLimit(1)
                let detail = detailText
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 10)).foregroundStyle(GFColor.textSecondary).lineLimit(1)
                        .frame(maxWidth: 150, alignment: .trailing)
                }
            }
        }
        .padding(12)
        .background(isSelected ? GFColor.cardActive : GFColor.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(isSelected ? GFColor.accent : GFColor.divider, lineWidth: isSelected ? 1.5 : 1))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Transferde alınan tutar; diğerlerinde (birden çok hesap varsa) hesap adı ve ödeme yöntemi.
    private var detailText: String {
        if item.type == .TRANSFER {
            guard let received = item.transferToAmount, let target = store.account(item.transferToAccountId),
                  target.currencyCode.caseInsensitiveCompare(item.currencyCode) != .orderedSame else { return "" }
            return "→ " + Money.format(received, currency: target.currency)
        }
        var parts: [String] = []
        if item.originalAmount != nil { parts.append("≈ " + Money.format(item.amount)) }
        if store.activeAccounts.count > 1, let account = store.account(item.accountId) { parts.append(account.displayName) }
        parts.append(item.paymentMethod.label)
        return parts.joined(separator: " · ")
    }

    /// Saat, arayüz dilinin 12/24 saat biçimiyle (Android `formatTimeHHmm`: "jmm" kalıbı; "14:30", "2:30 PM").
    private static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return formatter.string(from: date)
    }
}

private struct EmptyState: View {
    let hasFilters: Bool
    let onClear: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "doc.plaintext")
                .font(.system(size: 24))
                .foregroundStyle(GFColor.accent)
                .frame(width: 54, height: 54)
                .background(GFColor.cardActive, in: Circle())
                .padding(.bottom, 8)
            Text(L(hasFilters ? "filtreye_uygun_islem_bulunamadi" : "bu_donemde_henuz_islem"))
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(GFColor.textPrimary)
            Text(L(hasFilters ? "arama_kelimesini_veya_secili" : "genel_bakis_ekranindaki_gelir"))
                .font(.system(size: 12))
                .foregroundStyle(GFColor.textSecondary)
            if hasFilters {
                Button(action: onClear) {
                    Text(L("filtreleri_temizle"))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(GFColor.accent)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(GFColor.accent))
                }
                .buttonStyle(.borderless)
                .padding(.top, 10)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(GFColor.divider))
    }
}
