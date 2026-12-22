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

/// Hesaplar ekranı (Android `AccountsScreen`): toplam varlık, hesap listesi, arşiv ve transfer.
struct AccountsView: View {
    let store: FinanceStore
    let onNewTransfer: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var editing: AccountEditorRequest?
    @State private var showArchived = false

    var body: some View {
        let balances = store.accountBalances
        let (total, approximate) = store.accountsTotal
        let active = store.accounts.filter { !$0.isArchived }
        let archived = store.accounts.filter(\.isArchived)

        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("acc_total")).font(.footnote).foregroundStyle(GFColor.textSecondary)
                        Text((approximate ? "≈ " : "") + formatSignedBalance(total, currency: store.mainCurrency))
                            .font(.system(size: 28, weight: .heavy)).foregroundStyle(total < -0.004 ? GFColor.red : GFColor.textPrimary)
                        Text(approximate ? L("acc_approx") : L("acc_total_hint", store.mainCurrency.code))
                            .font(.caption).foregroundStyle(GFColor.textSecondary)
                        Button {
                            dismiss()
                            onNewTransfer()
                        } label: {
                            Label(L("transfer_new"), systemImage: "arrow.left.arrow.right")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(GFColor.blue)
                        .disabled(active.count < 2)
                        .padding(.top, 6)
                        if active.count < 2 {
                            Text(L("transfer_need_two")).font(.caption2).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(GFColor.card)

                Section {
                    ForEach(active, id: \.id) { account in
                        AccountRow(account: account, balance: balances[account.id])
                            .contentShape(Rectangle())
                            .onTapGesture { editing = .edit(account.id) }
                    }
                    Button {
                        editing = .new
                    } label: {
                        Label(L("acc_add"), systemImage: "plus").foregroundStyle(GFColor.accent)
                    }
                }
                .listRowBackground(GFColor.card)

                if !archived.isEmpty {
                    Section {
                        DisclosureGroup("\(L("acc_archived_section")) (\(archived.count))", isExpanded: $showArchived) {
                            ForEach(archived, id: \.id) { account in
                                AccountRow(account: account, balance: balances[account.id])
                                    .opacity(0.55)
                                    .contentShape(Rectangle())
                                    .onTapGesture { editing = .edit(account.id) }
                            }
                        }
                    }
                    .listRowBackground(GFColor.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(GFColor.surface.ignoresSafeArea())
            .navigationTitle(L("acc_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("kapat")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { editing = .new } label: { Image(systemName: "plus") }
                        .accessibilityLabel(L("acc_add"))
                }
            }
            .sheet(item: $editing) { request in
                AccountEditorView(store: store, account: request.accountId.flatMap { store.account($0) })
            }
        }
        // Transfer silme bu ekranda yapılır; "Geri Al" sayfanın arkasında kalmasın.
        .noticeBar(store: store, bottomPadding: 24)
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

private struct AccountRow: View {
    let account: AccountRecord
    let balance: AccountBalance?

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(symbol: account.accountType.symbol, color: account.accountType.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(GFColor.textPrimary)
                Text("\(account.accountType.label) · \(account.currencyCode)").font(.caption).foregroundStyle(GFColor.textSecondary)
            }
            Spacer()
            let value = balance?.balance ?? account.openingBalance
            Text(((balance?.approximate ?? false) ? "≈ " : "") + formatSignedBalance(value, currency: account.currency))
                .font(.subheadline.bold())
                .foregroundStyle(value < -0.004 ? GFColor.red : GFColor.textPrimary)
        }
        .padding(.vertical, 4)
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

                Section(L("acc_type")) {
                    Picker(L("acc_type"), selection: $type) {
                        ForEach(AccountType.allCases, id: \.self) { option in
                            Label(option.label, systemImage: option.symbol).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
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
