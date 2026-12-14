import SwiftUI

/// Gelir/gider ekleme ve düzenleme sayfası (Android `TransactionEditorSheet`).
struct TransactionEditorView: View {
    let store: FinanceStore
    let existing: TransactionItem?

    @Environment(\.dismiss) private var dismiss

    @State private var type: TransactionType
    @State private var amountText: String
    @State private var currency: AppCurrency
    @State private var title: String
    @State private var category: TransactionCategory
    @State private var subCategoryId: String?
    @State private var paymentMethod: PaymentMethod
    @State private var accountId: String
    @State private var date: Date
    @State private var isRecurring: Bool
    @State private var frequency: RecurringFrequency
    @State private var dayOfWeek: Int
    @State private var dayOfMonth: Int
    @State private var note: String
    @State private var confirmDelete = false
    @FocusState private var amountFocused: Bool

    init(store: FinanceStore, request: EditorRequest) {
        self.store = store
        let item: TransactionItem?
        let newType: TransactionType
        var presetCategory: TransactionCategory?
        switch request {
        case .new(let t): item = nil; newType = t
        case .newExpense(let c): item = nil; newType = .EXPENSE; presetCategory = c
        case .edit(let i): item = i; newType = i.type
        case .newTransfer: item = nil; newType = .EXPENSE
        }
        existing = item
        let now = Date()
        let calendar = Calendar.current
        _type = State(initialValue: newType)
        _amountText = State(initialValue: item.map { Money.inputText($0.amount) } ?? "")
        _currency = State(initialValue: item.flatMap { AppCurrency.fromCode($0.currencyCode) } ?? store.mainCurrency)
        _title = State(initialValue: item?.title ?? "")
        _category = State(initialValue: item?.category ?? presetCategory ?? (newType == .INCOME ? .SALARY : .DINING))
        _subCategoryId = State(initialValue: item?.subCategoryId)
        _paymentMethod = State(initialValue: item?.paymentMethod ?? .CREDIT_CARD)
        _accountId = State(initialValue: item?.accountId ?? AccountBalances.defaultAccountId)
        _date = State(initialValue: item?.date ?? now)
        _isRecurring = State(initialValue: item?.isRecurring ?? false)
        _frequency = State(initialValue: item?.recurringFrequency ?? .MONTHLY)
        _dayOfWeek = State(initialValue: item?.recurringDayOfWeek ?? calendar.component(.weekday, from: now))
        _dayOfMonth = State(initialValue: item?.recurringDayOfMonth ?? calendar.component(.day, from: now))
        _note = State(initialValue: item?.note ?? "")
    }

    private var parsedAmount: Double? { Money.parseInput(amountText) }
    private var isValid: Bool { parsedAmount != nil }
    private var accentColor: Color { type == .INCOME ? GFColor.green : GFColor.red }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("", selection: $type) {
                        Text(L("gider_2")).tag(TransactionType.EXPENSE)
                        Text(L("gelir_3")).tag(TransactionType.INCOME)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .onChange(of: type) { _, newType in
                        if category.defaultType != newType {
                            category = newType == .INCOME ? .SALARY : .DINING
                            subCategoryId = nil
                        }
                    }

                    HStack(spacing: 8) {
                        Menu {
                            ForEach(AppCurrency.sorted(for: L10n.locale)) { option in
                                Button("\(option.symbol)  \(option.displayName(locale: L10n.locale)) (\(option.code))") { currency = option }
                            }
                        } label: {
                            Text(currency.symbol)
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(accentColor)
                                .frame(minWidth: 44)
                        }
                        .accessibilityLabel(L("para_birimini_degistir"))
                        TextField(L("tutar"), text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .focused($amountFocused)
                    }
                    .listRowBackground(GFColor.card)

                    TextField(L("orn_migros_market_akaryakit"), text: $title)
                        .listRowBackground(GFColor.card)
                } header: {
                    Text(L("tutar"))
                }

                Section(L("kategori")) {
                    CategoryGrid(categories: TransactionCategory.selectable(for: type), selected: $category)
                        .onChange(of: category) { _, _ in subCategoryId = nil }
                        .listRowBackground(GFColor.card)

                    let subs = store.subCategories(of: category)
                    if !subs.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(subs, id: \.id) { sub in
                                    let selected = subCategoryId == sub.id
                                    Button {
                                        subCategoryId = selected ? nil : sub.id
                                    } label: {
                                        Label(sub.isCustom ? sub.nameKey : L(sub.nameKey), systemImage: MaterialSymbol.sf(sub.iconName))
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 7)
                                            .foregroundStyle(selected ? .black : GFColor.textMuted)
                                            .background(selected ? GFColor.subCategoryAccent(sub.sortOrder) : GFColor.surface, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .listRowBackground(GFColor.card)
                    }
                }

                Section {
                    if type == .EXPENSE {
                        Picker(L("odeme_yontemi"), selection: $paymentMethod) {
                            ForEach(PaymentMethod.allCases, id: \.self) { method in
                                Label(method.label, systemImage: method.symbol).tag(method)
                            }
                        }
                    }
                    if store.activeAccounts.count > 1 {
                        Picker(L("acc_field"), selection: $accountId) {
                            ForEach(store.activeAccounts, id: \.id) { account in
                                Text("\(account.displayName) (\(account.currencyCode))").tag(account.id)
                            }
                        }
                    }
                    DatePicker(L("tarih"), selection: $date)
                }
                .listRowBackground(GFColor.card)

                Section {
                    Toggle(L("sabit_tekrarlayan"), isOn: $isRecurring.animation())
                    if isRecurring {
                        Picker(L("tekrarlama_ayarlari"), selection: $frequency) {
                            ForEach(RecurringFrequency.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        switch frequency {
                        case .WEEKLY:
                            Picker(L("ios_repeat_day"), selection: $dayOfWeek) {
                                ForEach(1...7, id: \.self) { day in
                                    Text(Calendar.current.weekdaySymbols(locale: L10n.locale)[day - 1]).tag(day)
                                }
                            }
                        case .MONTHLY:
                            Picker(L("ios_repeat_day"), selection: $dayOfMonth) {
                                ForEach(1...31, id: \.self) { Text(L("gun", $0)).tag($0) }
                            }
                        case .DAILY:
                            EmptyView()
                        }
                    }
                }
                .listRowBackground(GFColor.card)

                Section {
                    TextField(L("aciklama_istege_bagli"), text: $note, axis: .vertical)
                        .lineLimit(2...5)
                }
                .listRowBackground(GFColor.card)

                if existing != nil {
                    Section {
                        Button(L("islemi_sil"), role: .destructive) { confirmDelete = true }
                            .frame(maxWidth: .infinity)
                    }
                    .listRowBackground(GFColor.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(GFColor.surface.ignoresSafeArea())
            .navigationTitle(existing == nil ? L("yeni_islem_ekle") : L("islemi_duzenle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("vazgec")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("kaydet"), action: save)
                        .bold()
                        .disabled(!isValid)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(L("tamam")) { amountFocused = false }
                }
            }
            .confirmationDialog(L("silme_islemini_onayliyor_musunuz"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(L("kaydi_sil"), role: .destructive) {
                    if let existing { store.delete(ids: [existing.id]) }
                    dismiss()
                }
                Button(L("vazgec"), role: .cancel) {}
            }
            .onAppear {
                if existing == nil { amountFocused = true }
            }
        }
    }

    private func save() {
        guard let amount = parsedAmount else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty
            ? (store.subCategoryName(subCategoryId) ?? category.label)
            : trimmedTitle
        let recurringId: String?
        if isRecurring {
            if let id = existing?.recurringId, !id.isEmpty {
                recurringId = id
            } else if existing?.isRecurring == true {
                recurringId = existing?.id
            } else {
                recurringId = UUID().uuidString
            }
        } else {
            recurringId = existing?.recurringId
        }
        let item = TransactionItem(
            id: existing?.id ?? UUID().uuidString,
            title: resolvedTitle,
            amount: amount,
            type: type,
            category: category,
            paymentMethod: paymentMethod,
            timestampMillis: date.millis,
            isAiScanned: existing?.isAiScanned ?? false,
            isRecurring: isRecurring,
            recurringFrequency: frequency,
            recurringDayOfWeek: dayOfWeek,
            recurringDayOfMonth: dayOfMonth,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            recurringId: recurringId,
            categoryId: category.id,
            subCategoryId: subCategoryId,
            currencyCode: currency.code,
            accountId: accountId,
            receiptUri: existing?.receiptUri
        )
        store.upsert(item)
        dismiss()
    }
}

/// Kategori seçim ızgarası.
private struct CategoryGrid: View {
    let categories: [TransactionCategory]
    @Binding var selected: TransactionCategory

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 12) {
            ForEach(categories) { category in
                let isSelected = category == selected
                Button {
                    selected = category
                } label: {
                    VStack(spacing: 6) {
                        CategoryIcon(symbol: category.symbol, color: category.color, size: 44)
                            .overlay(Circle().stroke(isSelected ? category.color : .clear, lineWidth: 2))
                        Text(category.label)
                            .font(.system(size: 10, weight: isSelected ? .bold : .regular))
                            .foregroundStyle(isSelected ? .white : GFColor.textSecondary)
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
}

private extension Calendar {
    func weekdaySymbols(locale: Locale) -> [String] {
        var copy = self
        copy.locale = locale
        return copy.weekdaySymbols
    }
}
