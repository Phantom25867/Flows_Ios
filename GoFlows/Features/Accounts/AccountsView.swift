import SwiftUI

extension AccountType {
    var label: String {
        switch self {
        case .CASH: return L("acc_type_cash")
        case .BANK: return L("acc_type_bank")
        case .CREDIT_CARD: return L("acc_type_credit")
        case .SAVINGS: return L("acc_type_savings")
        }
    }

    var symbol: String {
        switch self {
        case .CASH: return "banknote.fill"
        case .BANK: return "building.columns.fill"
        case .CREDIT_CARD: return "creditcard.fill"
        case .SAVINGS: return "dollarsign.circle.fill"
        }
    }

    /// Açık temada beyaz kart üstünde okunması için koyulaşan tür rengi (Android `accountTypeColor`).
    var color: Color {
        let light = GFColor.isLight
        switch self {
        case .CASH: return Color(hex: light ? "#059669" : "#10B981")
        case .BANK: return Color(hex: light ? "#0284C7" : "#38BDF8")
        case .CREDIT_CARD: return Color(hex: light ? "#D97706" : "#F59E0B")
        case .SAVINGS: return Color(hex: light ? "#7C3AED" : "#A78BFA")
        }
    }
}

extension AccountRecord {
    var accountType: AccountType { AccountType.fromStorage(type) }
    var currency: AppCurrency { AppCurrency.fromCode(currencyCode) ?? MoneyPreferences.main }
    var isDefault: Bool { id == AccountBalances.defaultAccountId }
}

/// İşaretli bakiye: eksi bakiye (ör. kredi kartı borcu) "-" ile yazılır; gizli modda işaret eklenmez.
func formatSignedBalance(_ amount: Double, currency: AppCurrency) -> String {
    let text = Money.format(amount, currency: currency)
    return amount < -0.004 && !MoneyPreferences.hidden ? "-" + text : text
}

/// Hesaplar ekranı (Android `AccountsScreen`): tam ekran sayfa; geri oku + başlık + "+", toplam varlık kartı
/// ("Yeni transfer" düğmesiyle), hesap kartları, "Hesap ekle" satırı ve açılır arşiv bölümü.
struct AccountsView: View {
    let store: FinanceStore
    let onNewTransfer: () -> Void
    /// Geri okunun yaptığı iş; verilmezse sayfa kendini kapatır (sheet ya da fullScreenCover).
    var onBack: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var editing: AccountEditorRequest?
    @State private var showArchived = false

    private func close() {
        if let onBack { onBack() } else { dismiss() }
    }

    var body: some View {
        let balances = store.accountBalances
        let (total, approximate) = store.accountsTotal
        let active = store.accounts.filter { !$0.isArchived }
        let archived = store.accounts.filter(\.isArchived)

        GFDetailFrame(title: L("acc_title"), onBack: close, trailing: {
            Button { editing = .new } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("acc_add"))
        }) {
            ScrollView {
                LazyVStack(spacing: 10) {
                    totalCard(total: total, approximate: approximate, canTransfer: active.count >= 2)

                    ForEach(active, id: \.id) { account in
                        Button { editing = .edit(account.id) } label: {
                            AccountRow(account: account, balance: balances[account.id])
                        }
                        .buttonStyle(.plain)
                    }

                    GFAddRowButton(title: L("acc_add")) { editing = .new }

                    if !archived.isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { showArchived.toggle() }
                        } label: {
                            HStack {
                                Text("\(L("acc_archived_section")) (\(archived.count))")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(GFColor.textSecondary)
                                Spacer()
                                Image(systemName: showArchived ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(GFColor.textSecondary)
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(showArchived ? .isSelected : [])

                        if showArchived {
                            ForEach(archived, id: \.id) { account in
                                Button { editing = .edit(account.id) } label: {
                                    AccountRow(account: account, balance: balances[account.id], dimmed: true)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
        }
        .sheet(item: $editing) { request in
            AccountEditorView(store: store, account: request.accountId.flatMap { store.account($0) })
        }
        // Transfer silme bu ekranda yapılır; "Geri Al" sayfanın arkasında kalmasın.
        .noticeBar(store: store, bottomPadding: 24)
    }

    /// Toplam varlık kartı (Android: 28 sp, ≈ ve açıklama, "Yeni transfer" düğmesi).
    private func totalCard(total: Double, approximate: Bool, canTransfer: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("acc_total")).font(.system(size: 13)).foregroundStyle(GFColor.textSecondary)
            Text((approximate ? "≈ " : "") + formatSignedBalance(total, currency: store.mainCurrency))
                .font(.system(size: 28, weight: .heavy))
                .foregroundStyle(total < -0.004 ? GFColor.red : GFColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(approximate ? L("acc_approx") : L("acc_total_hint", store.mainCurrency.code))
                .font(.system(size: 12)).foregroundStyle(GFColor.textSecondary)
            Button {
                // Önce transfer isteği (Ayarlar'a dönüş iptal edilir), sonra sayfa kapanır.
                onNewTransfer()
                close()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(canTransfer ? GFColor.blue : GFColor.textSecondary)
                    Text(L("transfer_new"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(canTransfer ? GFColor.textPrimary : GFColor.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(canTransfer ? GFColor.cardActive : GFColor.surface,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canTransfer)
            .padding(.top, 4)
            if !canTransfer {
                Text(L("transfer_need_two")).font(.system(size: 11)).foregroundStyle(GFColor.textSecondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

enum AccountEditorRequest: Identifiable {
    case new
    case edit(String)

    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let id): return id
        }
    }

    var accountId: String? {
        if case .edit(let id) = self { return id }
        return nil
    }
}

/// Hesap kartı (Android `AccountRow`): tür simgesi, ad, "tür · birim", işaretli bakiye. Arşivdeki hesap soluk görünür.
private struct AccountRow: View {
    let account: AccountRecord
    let balance: AccountBalance?
    var dimmed = false

    var body: some View {
        let value = balance?.balance ?? account.openingBalance
        let color = account.accountType.color
        HStack(spacing: 12) {
            Image(systemName: account.accountType.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(color.opacity(dimmed ? 0.5 : 1))
                .frame(width: 42, height: 42)
                .background(color.opacity(dimmed ? 0.08 : 0.18), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(account.displayName)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(dimmed ? GFColor.textSecondary : GFColor.textPrimary)
                    .lineLimit(1)
                Text("\(account.accountType.label) · \(account.currencyCode)")
                    .font(.system(size: 12))
                    .foregroundStyle(GFColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(((balance?.approximate ?? false) ? "≈ " : "") + formatSignedBalance(value, currency: account.currency))
                .font(.system(size: 15, weight: .heavy))
                .foregroundStyle(dimmed ? GFColor.textSecondary : (value < -0.004 ? GFColor.red : GFColor.textPrimary))
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GFColor.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Listenin sonundaki "+ Ekle" satırı (Android Hesaplar ve Yatırımlar): yüzey renginde, çerçeveli, ortalı.
struct GFAddRowButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 16, weight: .semibold))
                Text(title).font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(GFColor.accent)
            .frame(maxWidth: .infinity)
            .padding(16)
            .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(GFColor.divider))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Hesap ekleme/düzenleme (Android `AccountEditorDialog`). Kredi kartında açılış bakiyesi borç olarak girilir ve eksi saklanır.
private struct AccountEditorView: View {
    let store: FinanceStore
    let account: AccountRecord?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var type: AccountType
    @State private var currency: AppCurrency
    @State private var openingText: String
    @State private var confirmDelete = false
    @FocusState private var openingFocused: Bool

    init(store: FinanceStore, account: AccountRecord?) {
        self.store = store
        self.account = account
        _name = State(initialValue: account?.displayName ?? "")
        _type = State(initialValue: account?.accountType ?? .BANK)
        _currency = State(initialValue: account?.currency ?? store.mainCurrency)
        _openingText = State(initialValue: account.flatMap {
            $0.openingBalance != 0 ? Money.moneyInputText(abs($0.openingBalance), currency: $0.currency) : nil
        } ?? "")
    }

    private var openingValue: Double? {
        openingText.trimmingCharacters(in: .whitespaces).isEmpty
            ? 0 : Money.parseInput(openingText, allowZero: true).map { Money.roundToCurrency($0, currency) }
    }

    /// Alan bırakılınca veya para birimi değişince bakiyeyi "60.000,00" biçimine getirir.
    private func formatOpeningText() {
        guard let value = Money.parseInput(openingText, allowZero: true) else { return }
        openingText = Money.moneyInputText(Money.roundToCurrency(value, currency), currency: currency)
    }

    var body: some View {
        let hasRecords = account.map { store.accountsWithRecords.contains($0.id) } ?? false
        let isDefault = account?.isDefault ?? false
        NavigationStack {
            Form {
                Section {
                    TextField(L("acc_name_hint"), text: $name.limited(to: 40))
                } header: { Text(L("acc_name")) }

                // Android gibi 2x2 tür kutucukları: seçili olan tür renginde çerçeveli.
                Section(L("acc_type")) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(AccountType.allCases, id: \.self) { option in
                            AccountTypeTile(type: option, selected: option == type) { type = option }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    Picker(L("acc_currency"), selection: $currency) {
                        ForEach(AppCurrency.byUsage) { option in
                            Text("\(option.symbol)  \(option.displayName(locale: L10n.locale)) (\(option.code))").tag(option)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .disabled(hasRecords)
                } footer: {
                    if hasRecords { Text(L("acc_currency_locked")) }
                }

                Section {
                    HStack {
                        TextField(type == .CREDIT_CARD ? L("acc_opening_debt") : L("acc_opening"), text: $openingText.limited(to: 16))
                            .keyboardType(.decimalPad)
                            .focused($openingFocused)
                            .onChange(of: openingFocused) { _, focused in
                                if !focused { formatOpeningText() }
                            }
                            .onChange(of: currency) { _, _ in formatOpeningText() }
                        Text(currency.symbol).foregroundStyle(GFColor.textSecondary)
                    }
                } header: {
                    Text(type == .CREDIT_CARD ? L("acc_opening_debt") : L("acc_opening"))
                } footer: {
                    Text(L("acc_opening_hint"))
                }

                if let account {
                    Section {
                        if isDefault {
                            Text(L("acc_default_locked")).font(.caption).foregroundStyle(GFColor.textSecondary)
                        } else {
                            Button(account.isArchived ? L("acc_unarchive") : L("acc_archive")) {
                                store.setArchived(account.id, !account.isArchived)
                                dismiss()
                            }
                            .foregroundStyle(GFColor.orange)
                            if hasRecords {
                                Text(L("acc_has_records")).font(.caption).foregroundStyle(GFColor.textSecondary)
                            } else {
                                Button(L("acc_delete"), role: .destructive) { confirmDelete = true }
                            }
                        }
                    }
                }
            }
            .navigationTitle(account == nil ? L("acc_add") : L("acc_edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("vazgec")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("kaydet")) {
                        guard let raw = openingValue else { return }
                        store.saveAccount(
                            id: account?.id,
                            name: name.trimmingCharacters(in: .whitespaces),
                            type: type,
                            currencyCode: currency.code,
                            openingBalance: type == .CREDIT_CARD ? -raw : raw
                        )
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || openingValue == nil)
                }
            }
            .alert(L("acc_delete"), isPresented: $confirmDelete) {
                Button(L("sil"), role: .destructive) {
                    if let account { store.deleteAccount(account.id) }
                    dismiss()
                }
                Button(L("vazgec"), role: .cancel) {}
            } message: {
                Text(account?.displayName ?? "")
            }
        }
    }
}

/// Hesap türü kutucuğu (Android `AccountEditorDialog` tür seçimi).
private struct AccountTypeTile: View {
    let type: AccountType
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: type.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(type.color)
                Text(type.label)
                    .font(.system(size: 12))
                    .foregroundStyle(selected ? GFColor.textPrimary : GFColor.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? GFColor.cardActive : GFColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? type.color : GFColor.divider))
            .contentShape(Rectangle())
        }
        // Form satırında her kutucuk ayrı dokunulsun diye.
        .buttonStyle(.borderless)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Hesaplar arası transfer (Android `TransferEditorDialog`). Transfer gelir veya gider sayılmaz.
struct TransferEditorView: View {
    let store: FinanceStore
    let existing: TransactionItem?

    @Environment(\.dismiss) private var dismiss
    @State private var fromId: String?
    @State private var toId: String?
    @State private var amountText: String
    @State private var receivedText: String
    /// Kullanıcı alınan tutarı elle değiştirdiyse kur önerisi artık üzerine yazmaz.
    @State private var receivedEdited: Bool
    @State private var note: String
    @State private var date: Date
    @State private var confirmDelete = false
    @FocusState private var focusedField: TransferField?

    private enum TransferField { case amount, received }

    init(store: FinanceStore, existing: TransactionItem?) {
        self.store = store
        self.existing = existing
        let candidates = store.accounts.filter { !$0.isArchived || $0.id == existing?.accountId || $0.id == existing?.transferToAccountId }
        let from = existing?.accountId ?? candidates.first?.id
        _fromId = State(initialValue: from)
        _toId = State(initialValue: existing?.transferToAccountId ?? candidates.first { $0.id != from }?.id)
        let sentCurrency = existing.flatMap { AppCurrency.fromCode($0.currencyCode) } ?? store.mainCurrency
        let receivedCurrency = store.account(existing?.transferToAccountId)?.currency ?? sentCurrency
        _amountText = State(initialValue: existing.map { Money.moneyInputText($0.amount, currency: sentCurrency) } ?? "")
        _receivedText = State(initialValue: existing?.transferToAmount.map { Money.moneyInputText($0, currency: receivedCurrency) } ?? "")
        _receivedEdited = State(initialValue: existing?.transferToAmount != nil)
        _note = State(initialValue: existing?.note ?? "")
        _date = State(initialValue: existing?.date ?? Date())
    }

    private var candidates: [AccountRecord] {
        store.accounts.filter { !$0.isArchived || $0.id == existing?.accountId || $0.id == existing?.transferToAccountId }
    }

    var body: some View {
        let from = store.account(fromId)
        let to = store.account(toId)
        let sameCurrency = from != nil && to != nil && from!.currencyCode == to!.currencyCode
        // Tutarlar hesabın para birimi hanesine yuvarlanır; sıfıra düşen tutar geçersizdir.
        let amount = Money.parseInput(amountText)
            .map { Money.roundToCurrency($0, from?.currency ?? store.mainCurrency) }.flatMap { $0 > 0 ? $0 : nil }
        let received = sameCurrency ? amount : Money.parseInput(receivedText)
            .map { Money.roundToCurrency($0, to?.currency ?? store.mainCurrency) }.flatMap { $0 > 0 ? $0 : nil }
        let sameAccount = fromId != nil && fromId == toId
        let canSave = from != nil && to != nil && !sameAccount && amount != nil && received != nil

        NavigationStack {
            Form {
                Section {
                    Picker(L("transfer_from"), selection: $fromId) {
                        ForEach(candidates, id: \.id) { Text("\($0.displayName) (\($0.currencyCode))").tag(Optional($0.id)) }
                    }
                    HStack {
                        TextField(L("transfer_amount"), text: $amountText.limited(to: 16))
                            .keyboardType(.decimalPad)
                            .focused($focusedField, equals: .amount)
                        Text(from?.currency.symbol ?? "").foregroundStyle(GFColor.textSecondary)
                    }
                    Picker(L("transfer_to"), selection: $toId) {
                        ForEach(candidates.filter { $0.id != fromId }, id: \.id) { Text("\($0.displayName) (\($0.currencyCode))").tag(Optional($0.id)) }
                    }
                    if !sameCurrency, let from, let to {
                        HStack {
                            TextField(L("transfer_received"), text: Binding(get: { receivedText }, set: {
                                receivedText = String($0.prefix(16))
                                receivedEdited = true
                            }))
                            .keyboardType(.decimalPad)
                            .focused($focusedField, equals: .received)
                            Text(to.currency.symbol).foregroundStyle(GFColor.textSecondary)
                        }
                        if let rateText = rateText(from: from, to: to, amount: amount, received: received) {
                            Text(rateText).font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if sameAccount { Text(L("transfer_same_account")).foregroundStyle(GFColor.red) }
                        Text(L("transfer_info"))
                    }
                }

                Section {
                    TransactionDateRow(date: $date)
                    TextField(L("transfer_note"), text: $note.limited(to: 120))
                }

                if existing != nil {
                    Section {
                        Button(L("sil"), role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(existing == nil ? L("transfer_new") : L("transfer_edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("vazgec")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("kaydet")) {
                        guard let from, let to, let amount, let received else { return }
                        store.saveTransaction(TransactionItem(
                            id: existing?.id ?? UUID().uuidString,
                            title: L("transfer"),
                            amount: amount,
                            type: .TRANSFER,
                            category: .TRANSFER,
                            paymentMethod: existing?.paymentMethod ?? .DEBIT_CARD,
                            timestampMillis: date.millis,
                            note: note.trimmingCharacters(in: .whitespaces),
                            categoryId: TransactionCategory.TRANSFER.id,
                            currencyCode: from.currencyCode,
                            accountId: from.id,
                            transferToAccountId: to.id,
                            transferToAmount: received
                        ))
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
            .confirmationDialog(L("silme_islemini_onayliyor_musunuz"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(L("sil"), role: .destructive) {
                    if let existing { store.deleteWithUndo(ids: [existing.id]) }
                    dismiss()
                }
            }
            // Tutar veya hesaplar değişince (elle düzenlenmemişse) karşı tutar güncel kurla önerilir.
            .onChange(of: amountText) { _, _ in refreshSuggestion() }
            // Alan bırakılınca tutar "60.000,00" biçimine getirilir.
            .onChange(of: focusedField) { old, _ in
                if old == .amount, let from = store.account(fromId) { amountText = Self.formatted(amountText, from.currency) }
                if old == .received, let to = store.account(toId) { receivedText = Self.formatted(receivedText, to.currency) }
            }
            .onChange(of: fromId) { _, newValue in
                if toId == newValue { toId = candidates.first { $0.id != newValue }?.id }
                receivedEdited = false
                refreshSuggestion()
            }
            .onChange(of: toId) { _, _ in
                receivedEdited = false
                refreshSuggestion()
            }
        }
    }

    private func refreshSuggestion() {
        guard !receivedEdited, let from = store.account(fromId), let to = store.account(toId),
              from.currencyCode != to.currencyCode else { return }
        guard let amount = Money.parseInput(amountText) else { receivedText = ""; return }
        if let suggested = AccountBalances.suggestTransferAmount(amount, fromCurrency: from.currencyCode, toCurrency: to.currencyCode,
                                                                 rates: store.rates.rates, fractionDigits: to.currency.fractionDigits) {
            receivedText = Money.moneyInputText(suggested, currency: to.currency)
        }
    }

    private static func formatted(_ text: String, _ currency: AppCurrency) -> String {
        guard let value = Money.parseInput(text) else { return text }
        return Money.moneyInputText(Money.roundToCurrency(value, currency), currency: currency)
    }

    /// Girilen iki tutardan gerçekleşen kur; yoksa günlük kur ("Kur: 1 EUR = 36,50 TRY").
    private func rateText(from: AccountRecord, to: AccountRecord, amount: Double?, received: Double?) -> String? {
        let effective: Double?
        if let amount, let received, amount > 0 { effective = received / amount } else {
            effective = store.rates.rates?.convert(1, from: from.currencyCode, to: to.currencyCode)
        }
        guard let rate = effective, rate > 0 else { return nil }
        let (base, quote, value) = rate >= 1 ? (from.currencyCode, to.currencyCode, rate) : (to.currencyCode, from.currencyCode, 1 / rate)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = MoneyPreferences.locale
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 4
        return L("transfer_rate", base, formatter.string(from: NSNumber(value: value)) ?? "\(value)", quote)
    }
}
