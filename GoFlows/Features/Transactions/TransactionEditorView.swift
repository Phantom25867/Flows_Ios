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
    /// Yerleşik kategorinin kimliği ya da özel kategori kimliği ("custom_...").
    @State private var categoryId: String
    @State private var subCategoryId: String?
    @State private var paymentMethod: PaymentMethod
    @State private var accountId: String
    @State private var date: Date
    @State private var isRecurring: Bool
    @State private var frequency: RecurringFrequency
    @State private var dayOfWeek: Int
    @State private var dayOfMonth: Int
    @State private var note: String
    /// "Aileye de ekle": kaydedilirken aileye ayrı bir kopya da yazılır (yalnızca yeni gelir / gider kaydında).
    @State private var alsoAddToFamily = false
    @State private var isAiScanned: Bool
    /// Tekrar günü elle seçildiyse tarih değişikliği onu ezmez.
    @State private var recurringDayEdited: Bool
    @State private var showUnsavedWarning = false
    @State private var showFullReceipt = false
    @State private var confirmDelete = false
    @State private var categorySheet: CustomCategorySheet?
    @State private var pendingDeletion: CustomCategorySheet?
    @FocusState private var amountFocused: Bool
    private let prefill: EditorPrefill?
    /// Gösterilecek fiş fotoğrafı: yeni taramadan ya da kayıtlı işlemin cihazdaki görselinden.
    private let receiptImage: UIImage?
    /// Düzenleyicinin ilk hâli: çıkışta kaydedilmemiş değişiklik uyarısı buna göre gösterilir.
    private let initialSnapshot: EditorSnapshot

    init(store: FinanceStore, request: EditorRequest) {
        self.store = store
        let item: TransactionItem?
        let newType: TransactionType
        var presetCategory: TransactionCategory?
        var prefill: EditorPrefill?
        switch request {
        case .new(let t): item = nil; newType = t
        case .newExpense(let c): item = nil; newType = .EXPENSE; presetCategory = c
        case .edit(let i): item = i; newType = i.type
        case .newTransfer: item = nil; newType = .EXPENSE
        case .prefilled(let p): item = nil; newType = p.type; prefill = p
        }
        self.prefill = prefill
        receiptImage = prefill?.receiptImage ?? ReceiptImageStore.load(item?.receiptUri)
        // Önceden doldurulan kategori yalnızca düzenleyicinin türündeyse kullanılır.
        let prefillCategoryId = prefill?.categoryId.flatMap { id in
            TransactionCategory.fromId(id)?.defaultType == newType ? id : nil
        }
        existing = item
        let now = Date()
        let calendar = Calendar.current
        _type = State(initialValue: newType)
        let initialCurrency = item.flatMap { AppCurrency.fromCode($0.currencyCode) }
            ?? prefill?.currencyCode.flatMap { AppCurrency.fromCode($0) } ?? store.mainCurrency
        _amountText = State(initialValue: (item?.amount ?? prefill?.amount)
            .map { Money.moneyInputText($0, currency: initialCurrency) } ?? "")
        _currency = State(initialValue: initialCurrency)
        _title = State(initialValue: item?.title ?? prefill?.title ?? "")
        // Taranan fişte kategori okunamadıysa seçim boş gelir; diğer yeni kayıtlarda en çok kullanılan kategori seçilidir.
        let defaultCategoryId = prefill?.receiptImage != nil ? "" : Self.mostUsedCategory(of: newType, in: store).id
        let initialCategoryId = item?.categoryId ?? prefillCategoryId ?? presetCategory?.id ?? defaultCategoryId
        _categoryId = State(initialValue: initialCategoryId)
        let initialSubCategoryId = item?.subCategoryId ?? (prefillCategoryId != nil ? prefill?.subCategoryId : nil)
        _subCategoryId = State(initialValue: initialSubCategoryId)
        _paymentMethod = State(initialValue: item?.paymentMethod ?? prefill?.paymentMethod ?? .CREDIT_CARD)
        // Yeni kayıtta ana hesap; arşivliyse ilk açık hesap.
        let active = store.activeAccounts
        let initialAccountId = item?.accountId ?? active.first(where: \.isDefault)?.id ?? active.first?.id
            ?? AccountBalances.defaultAccountId
        _accountId = State(initialValue: initialAccountId)
        _date = State(initialValue: item?.date ?? now)
        _isRecurring = State(initialValue: item?.isRecurring ?? false)
        _frequency = State(initialValue: item?.recurringFrequency ?? .MONTHLY)
        _dayOfWeek = State(initialValue: item?.recurringDayOfWeek ?? calendar.component(.weekday, from: now))
        _dayOfMonth = State(initialValue: item?.recurringDayOfMonth ?? calendar.component(.day, from: now))
        _note = State(initialValue: item?.note ?? prefill?.note ?? "")
        let scanned = item?.isAiScanned ?? prefill?.isAiScanned ?? false
        _isAiScanned = State(initialValue: scanned)
        _recurringDayEdited = State(initialValue: item?.isRecurring == true)
        initialSnapshot = EditorSnapshot(
            type: newType, amount: item?.amount ?? prefill?.amount, title: item?.title ?? prefill?.title ?? "",
            note: item?.note ?? prefill?.note ?? "", categoryId: initialCategoryId, subCategoryId: initialSubCategoryId,
            paymentMethod: item?.paymentMethod ?? prefill?.paymentMethod ?? .CREDIT_CARD,
            isRecurring: item?.isRecurring ?? false, frequency: item?.recurringFrequency ?? .MONTHLY,
            dayOfWeek: item?.recurringDayOfWeek ?? calendar.component(.weekday, from: now),
            dayOfMonth: item?.recurringDayOfMonth ?? calendar.component(.day, from: now),
            isAiScanned: scanned, currencyCode: initialCurrency.code, accountId: initialAccountId, date: item?.date ?? now)
    }

    /// Bu türde en çok kullanılan yerleşik kategori (Android `categoryUsage`); eşitlikte listedeki ilk.
    private static func mostUsedCategory(of type: TransactionType, in store: FinanceStore) -> TransactionCategory {
        var usage: [TransactionCategory: Int] = [:]
        for item in store.transactions where item.type == type { usage[item.category, default: 0] += 1 }
        let options = TransactionCategory.selectable(for: type)
        var best = options.first ?? .fallback(for: type)
        for option in options where (usage[option] ?? 0) > (usage[best] ?? 0) { best = option }
        return best
    }

    private var currentSnapshot: EditorSnapshot {
        EditorSnapshot(
            type: type, amount: Money.parseInput(amountText), title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            note: note.trimmingCharacters(in: .whitespacesAndNewlines), categoryId: categoryId, subCategoryId: subCategoryId,
            paymentMethod: paymentMethod, isRecurring: isRecurring, frequency: frequency, dayOfWeek: dayOfWeek,
            dayOfMonth: dayOfMonth, isAiScanned: isAiScanned, currencyCode: currency.code, accountId: accountId, date: date)
    }

    /// Kaydedilmemiş değişiklik var mı. Taranan fiş hiç kaydedilmediği için her çıkışta onay ister.
    private var isDirty: Bool {
        prefill?.receiptImage != nil || currentSnapshot != initialSnapshot
    }

    /// Hesap değişince: tutar önceki hesabın biriminde girilmişse yeni hesabın birimine geçilir; elle seçilmiş
    /// farklı bir birim (ör. yurt dışı harcaması) korunur.
    private func selectAccount(_ id: String) {
        let previous = store.account(accountId)
        if let next = store.account(id), previous == nil || previous?.currency == currency { currency = next.currency }
        accountId = id
    }

    /// Hesap seçicide gösterilenler: açık hesaplar ve kayıt arşivlenmiş bir hesaptaysa o hesap.
    private var pickerAccounts: [AccountRecord] {
        let active = store.activeAccounts
        guard let current = store.account(accountId), !active.contains(where: { $0.id == current.id }) else { return active }
        return active + [current]
    }

    /// Bütçe ve raporlarda kullanılan kategori: özel kategoride türüne uygun "Diğer".
    private var category: TransactionCategory {
        TransactionCategory.fromId(categoryId).flatMap { $0.defaultType == type ? $0 : nil } ?? .fallback(for: type)
    }

    private var categoryLabel: String {
        store.customCategory(categoryId)?.nameKey ?? category.label
    }

    /// "Aileye de ekle" anahtarı: kullanıcı bir aileye üyeyse, yeni kayıtta ve tür gelir / giderse görünür.
    private var canAlsoAddToFamily: Bool {
        existing == nil && (type == .EXPENSE || type == .INCOME) && store.family?.household != nil
    }

    /// Girilen tutar, seçili para biriminin hanesine yuvarlanmış hâliyle (¥ 0,4 gibi sıfıra düşen tutar geçersizdir).
    private var parsedAmount: Double? {
        Money.parseInput(amountText).map { Money.roundToCurrency($0, currency) }.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Alan bırakılınca veya para birimi değişince tutarı "60.000,00" biçimine getirir.
    private func formatAmountText() {
        guard let value = Money.parseInput(amountText) else { return }
        amountText = Money.moneyInputText(Money.roundToCurrency(value, currency), currency: currency)
    }
    private var isValid: Bool { parsedAmount != nil }
    private var accentColor: Color { type == .INCOME ? GFColor.green : GFColor.red }

    var body: some View {
        NavigationStack {
            Form {
                if let receipt = receiptImage {
                    Section {
                        Image(uiImage: receipt)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 220)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                            .onTapGesture { showFullReceipt = true }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel(L("fis_fotografi_tam_ekran_2"))
                    } footer: {
                        Text(L("fis_fotografi_tam_ekran"))
                    }
                }
                Section {
                    // Android'deki gibi tür seçici yalnızca var olan kaydı düzenlerken görünür; yenide başlık türü söyler.
                    if existing != nil {
                    Picker("", selection: $type) {
                        Text(L("gider_2")).tag(TransactionType.EXPENSE)
                        Text(L("gelir_3")).tag(TransactionType.INCOME)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .onChange(of: type) { _, newType in
                        // Tür değişince kategori seçimi yeni türün en çok kullanılanından başlar.
                        categoryId = Self.mostUsedCategory(of: newType, in: store).id
                        subCategoryId = nil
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
                                .foregroundStyle(accentColor)
                                .frame(minWidth: 44)
                        }
                        .accessibilityLabel(L("para_birimini_degistir"))
                        TextField(L("tutar"), text: $amountText.limited(to: 16))
                            .keyboardType(.decimalPad)
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .focused($amountFocused)
                            .onChange(of: amountFocused) { _, focused in
                                if !focused { formatAmountText() }
                            }
                            .onChange(of: currency) { _, _ in formatAmountText() }
                    }
                    .listRowBackground(GFColor.card)

                    TextField(L("aciklama_istege_bagli"), text: $title, prompt: Text(L("orn_migros_market_akaryakit")))
                        .listRowBackground(GFColor.card)
                } header: {
                    Text(L("tutar"))
                }

                Section(L("kategori")) {
                    CategoryGrid(entries: categoryEntries, selectedId: categoryId,
                                 onSelect: { categoryId = $0; subCategoryId = nil },
                                 onAdd: { categorySheet = .newCategory(type) },
                                 onEdit: { id in categorySheet = .renameCategory(id) },
                                 onDelete: { id in pendingDeletion = .renameCategory(id) })
                        .listRowBackground(GFColor.card)
                    if !store.customCategories.isEmpty {
                        Text(L("ozel_kategori_basili_tut")).font(.caption2).foregroundStyle(GFColor.textSecondary)
                            .listRowBackground(GFColor.card)
                    }

                    let subs = orderedSubCategories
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
                                    .contextMenu {
                                        if sub.isCustom {
                                            Button { categorySheet = .renameSubCategory(sub.id) } label: {
                                                Label(L("duzenle"), systemImage: "pencil")
                                            }
                                            Button(role: .destructive) { pendingDeletion = .renameSubCategory(sub.id) } label: {
                                                Label(L("sil"), systemImage: "trash")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .listRowBackground(GFColor.card)
                    }
                }

                Section {
                    TransactionDateRow(date: $date)
                        .onChange(of: date) { _, picked in
                            // Tekrar günü, kullanıcı ayrıca seçmediyse işlemin tarihinden gelir.
                            guard !recurringDayEdited else { return }
                            dayOfMonth = Calendar.current.component(.day, from: picked)
                            dayOfWeek = Calendar.current.component(.weekday, from: picked)
                        }
                    if pickerAccounts.count > 1 {
                        Picker(L("acc_field"), selection: Binding(get: { accountId }, set: { selectAccount($0) })) {
                            ForEach(pickerAccounts, id: \.id) { account in
                                Text("\(account.displayName) (\(account.currencyCode))").tag(account.id)
                            }
                        }
                    }
                    TextField(L("transfer_note"), text: $note.limited(to: 2000), axis: .vertical)
                        .lineLimit(1...4)
                    Picker(L("odeme_yontemi"), selection: $paymentMethod) {
                        ForEach(PaymentMethod.allCases, id: \.self) { method in
                            Label(method.label, systemImage: method.symbol).tag(method)
                        }
                    }
                    if prefill?.isAiScanned == true || existing?.isAiScanned == true {
                        Toggle(isOn: $isAiScanned) { Label(L("ai_fisli"), systemImage: "sparkles") }
                            .tint(GFColor.accent)
                    }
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
                            Picker(L("ios_repeat_day"), selection: Binding(get: { dayOfWeek }, set: { dayOfWeek = $0; recurringDayEdited = true })) {
                                ForEach(1...7, id: \.self) { day in
                                    Text(Calendar.current.weekdaySymbols(locale: L10n.locale)[day - 1]).tag(day)
                                }
                            }
                        case .MONTHLY:
                            Picker(L("ios_repeat_day"), selection: Binding(get: { dayOfMonth }, set: { dayOfMonth = $0; recurringDayEdited = true })) {
                                ForEach(1...31, id: \.self) { Text(L("gun", $0)).tag($0) }
                            }
                        case .DAILY:
                            EmptyView()
                        }
                    }
                }
                .listRowBackground(GFColor.card)

                if canAlsoAddToFamily {
                    Section {
                        Toggle(L("fam_also_add"), isOn: $alsoAddToFamily)
                    } footer: {
                        Text(L("fam_also_add_hint"))
                    }
                    .listRowBackground(GFColor.card)
                }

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
            .navigationTitle(existing != nil ? L("islemi_duzenle") : (type == .INCOME ? L("gelir_ekle") : L("gider_ekle")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("vazgec")) {
                        if isDirty { showUnsavedWarning = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("kaydet"), action: save)
                        .bold()
                        .tint(accentColor)
                        .disabled(!isValid)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(L("tamam")) { amountFocused = false }
                }
            }
            .confirmationDialog(L("silme_islemini_onayliyor_musunuz"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(L("kaydi_sil"), role: .destructive) {
                    if let existing { store.deleteWithUndo(ids: [existing.id]) }
                    dismiss()
                }
                Button(L("vazgec"), role: .cancel) {}
            }
            // Kaydedilmemiş değişiklikle çıkışta sorulur; sayfa aşağı kaydırılarak da kapatılamaz.
            .alert(L("islem_kaydedilmedi"), isPresented: $showUnsavedWarning) {
                Button(L("kaydi_sil"), role: .destructive) { dismiss() }
                if isValid { Button(L("kaydet"), action: save) }
                Button(L("vazgec"), role: .cancel) {}
            } message: {
                Text(L("islemi_kaydetmeden_cikiyorsunuz"))
            }
            .fullScreenCover(isPresented: $showFullReceipt) {
                if let receiptImage { FullScreenReceipt(image: receiptImage) }
            }
            .onAppear {
                if existing == nil { amountFocused = true }
            }
            .sheet(item: $categorySheet) { request in
                CustomCategoryEditor(store: store, request: request) { newCategoryId, newSubId in
                    if let newCategoryId {
                        categoryId = newCategoryId
                        subCategoryId = newSubId
                    }
                }
            }
            .alert(L("sil"), isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })) {
                Button(L("sil"), role: .destructive) {
                    switch pendingDeletion {
                    case .renameCategory(let id):
                        store.deleteCustomCategory(id)
                        if categoryId == id {
                            categoryId = TransactionCategory.fallback(for: type).id
                            subCategoryId = nil
                        }
                    case .renameSubCategory(let id):
                        store.deleteCustomSubCategory(id)
                        if subCategoryId == id { subCategoryId = nil }
                    default: break
                    }
                    pendingDeletion = nil
                }
                Button(L("vazgec"), role: .cancel) { pendingDeletion = nil }
            } message: {
                switch pendingDeletion {
                case .renameSubCategory: Text(L("ozel_alt_kategori_silme_notu"))
                default: Text(L("ozel_kategori_silme_notu"))
                }
            }
        }
        .interactiveDismissDisabled(isDirty)
    }

    private func save() {
        guard let amount = parsedAmount else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty ? categoryLabel : trimmedTitle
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
        let itemId = existing?.id ?? UUID().uuidString
        // Yeni taranan fiş fotoğrafı cihazda saklanır; yoksa kayıtlı görsel korunur.
        let receiptUri = prefill?.receiptImage.flatMap { ReceiptImageStore.save($0, id: itemId) } ?? existing?.receiptUri
        let item = TransactionItem(
            id: itemId,
            title: resolvedTitle,
            amount: amount,
            type: type,
            category: category,
            paymentMethod: paymentMethod,
            timestampMillis: date.millis,
            isAiScanned: isAiScanned,
            isRecurring: isRecurring,
            recurringFrequency: frequency,
            recurringDayOfWeek: dayOfWeek,
            recurringDayOfMonth: dayOfMonth,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            recurringId: recurringId,
            categoryId: store.customCategory(categoryId) != nil ? categoryId : category.id,
            subCategoryId: subCategoryId,
            currencyCode: currency.code,
            accountId: accountId,
            receiptUri: receiptUri
        )
        store.saveTransaction(item)
        // Sesle girilen harcamada ürün fiyatı da kaydedilir (yalnızca yeni, doldurulmuş kayıtta).
        prefill?.onSaved?(item)
        // Aileye yeni kimlikli tek bir kopya yazılır (tekrarlayan kayıtta sonraki tekrarlar aileye gitmez).
        if alsoAddToFamily, canAlsoAddToFamily, let family = store.family,
           let copy = FamilyModels.familyCopy(of: item) {
            family.saveTransaction(.init(item: copy, createdBy: family.uid))
        }
        dismiss()
    }
}

extension TransactionEditorView {
    /// Alt kategoriler: çok kullanılan önce, "Diğer" her zaman en sonda (Android `dialogSubCategories`).
    fileprivate var orderedSubCategories: [SubCategoryRecord] {
        let subs = store.subCategoriesByParent[categoryId] ?? []
        var usage: [String: Int] = [:]
        for item in store.transactions where item.type == type {
            if let id = item.subCategoryId { usage[id, default: 0] += 1 }
        }
        return subs.sorted { a, b in
            let aOther = a.id.hasSuffix("_other"), bOther = b.id.hasSuffix("_other")
            if aOther != bOther { return bOther }
            let aUse = usage[a.id] ?? 0, bUse = usage[b.id] ?? 0
            return aUse != bUse ? aUse > bUse : a.sortOrder < b.sortOrder
        }
    }

    /// Kategoriler kullanım sıklığına göre, "Diğer" her zaman en sonda (Android `orderedCategoryGroups`).
    fileprivate var categoryEntries: [CategoryEntry] {
        var usage: [String: Int] = [:]
        for item in store.transactions where item.type == type { usage[item.categoryId, default: 0] += 1 }
        let otherId = TransactionCategory.fallback(for: type).id
        return allCategoryEntries.enumerated().sorted { a, b in
            let aOther = a.element.id == otherId, bOther = b.element.id == otherId
            if aOther != bOther { return bOther }
            let aUse = usage[a.element.id] ?? 0, bUse = usage[b.element.id] ?? 0
            return aUse != bUse ? aUse > bUse : a.offset < b.offset
        }.map(\.element)
    }

    /// Yerleşik kategoriler ve ardından kullanıcının eklediği kategoriler.
    private var allCategoryEntries: [CategoryEntry] {
        TransactionCategory.selectable(for: type).map {
            CategoryEntry(id: $0.id, label: $0.label, symbol: $0.symbol, color: $0.color, isCustom: false)
        } + store.customCategories(of: type).map {
            CategoryEntry(id: $0.id, label: $0.nameKey, symbol: MaterialSymbol.sf($0.iconName), color: Color(hex: $0.colorHex), isCustom: true)
        }
    }
}

/// Düzenleyicinin ilk hâliyle karşılaştırılan form özeti (Android `TransactionEditorSnapshot`).
private struct EditorSnapshot: Equatable {
    var type: TransactionType
    var amount: Double?
    var title: String
    var note: String
    var categoryId: String
    var subCategoryId: String?
    var paymentMethod: PaymentMethod
    var isRecurring: Bool
    var frequency: RecurringFrequency
    var dayOfWeek: Int
    var dayOfMonth: Int
    var isAiScanned: Bool
    var currencyCode: String
    var accountId: String
    var date: Date
}

/// Fiş fotoğrafı tam ekran; dokununca kapanır.
private struct FullScreenReceipt: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
            .contentShape(Rectangle())
            .onTapGesture { dismiss() }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(L("kapat"))
    }
}

fileprivate struct CategoryEntry: Identifiable {
    let id: String
    let label: String
    let symbol: String
    let color: Color
    let isCustom: Bool
}

/// Kategori seçim ızgarası; sonda "Kategori ekle" kutusu, özel kategorilerde basılı tutma menüsü.
private struct CategoryGrid: View {
    let entries: [CategoryEntry]
    let selectedId: String
    let onSelect: (String) -> Void
    let onAdd: () -> Void
    let onEdit: (String) -> Void
    let onDelete: (String) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 12) {
            ForEach(entries) { entry in
                let isSelected = entry.id == selectedId
                Button {
                    onSelect(entry.id)
                } label: {
                    tile(symbol: entry.symbol, color: entry.color, label: entry.label, isSelected: isSelected)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if entry.isCustom {
                        Button { onEdit(entry.id) } label: { Label(L("duzenle"), systemImage: "pencil") }
                        Button(role: .destructive) { onDelete(entry.id) } label: { Label(L("sil"), systemImage: "trash") }
                    }
                }
            }
            Button(action: onAdd) {
                tile(symbol: "plus", color: GFColor.accent, label: L("kategori_ekle"), isSelected: false)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
    }

    private func tile(symbol: String, color: Color, label: String, isSelected: Bool) -> some View {
        VStack(spacing: 6) {
            CategoryIcon(symbol: symbol, color: color, size: 44)
                .overlay(Circle().stroke(isSelected ? color : .clear, lineWidth: 2))
            Text(label)
                .font(.system(size: 10, weight: isSelected ? .bold : .regular))
                .foregroundStyle(isSelected ? GFColor.textPrimary : GFColor.textSecondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

private extension Calendar {
    func weekdaySymbols(locale: Locale) -> [String] {
        var copy = self
        copy.locale = locale
        return copy.weekdaySymbols
    }
}
