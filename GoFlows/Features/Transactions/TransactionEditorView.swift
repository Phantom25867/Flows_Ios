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
    @State private var categorySheet: CustomCategorySheet?
    @State private var pendingDeletion: CustomCategorySheet?
    @State private var subCategoryPicker: SubCategoryPickRequest?
    @State private var recurringSheet: RecurringSheetRequest?
    @FocusState private var focusedField: EditorField?
    private enum EditorField { case amount, title, note }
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
        _title = State(initialValue: item.map { TransactionTitle.editable($0.title) } ?? prefill?.title ?? "")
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
            type: newType, amount: item?.amount ?? prefill?.amount, title: item.map { TransactionTitle.editable($0.title) } ?? prefill?.title ?? "",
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

    /// "AI Fişli" kutucuğu yalnızca taranmış kayıtta açıktır; diğerlerinde soluk görünür (Android).
    private var canToggleAiScanned: Bool {
        prefill?.receiptImage != nil || prefill?.isAiScanned == true || existing?.isAiScanned == true
    }

    private var titleText: String {
        existing != nil ? L("islemi_duzenle") : (type == .INCOME ? L("gelir_ekle") : L("gider_ekle"))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    Group {
                        // Android'deki gibi tür seçici yalnızca var olan kaydı düzenlerken görünür; yenide başlık türü söyler.
                        if existing != nil { typeSelector }
                        if let receiptImage {
                            EditorReceiptPhoto(image: receiptImage) { showFullReceipt = true }
                        }
                    }
                    amountRow
                    EditorFieldBox(label: L("aciklama_istege_bagli"), isFocused: focusedField == .title) {
                        TextField("", text: $title, prompt: Text(L("orn_migros_market_akaryakit")))
                            .font(.system(size: 15))
                            .foregroundStyle(GFColor.textPrimary)
                            .focused($focusedField, equals: .title)
                            .submitLabel(.done)
                            .accessibilityLabel(L("aciklama_istege_bagli"))
                    }
                    categorySection
                    TransactionDateCard(date: $date)
                        .onChange(of: date) { _, picked in
                            // Tekrar günü, kullanıcı ayrıca seçmediyse işlemin tarihinden gelir.
                            guard !recurringDayEdited else { return }
                            dayOfMonth = Calendar.current.component(.day, from: picked)
                            dayOfWeek = Calendar.current.component(.weekday, from: picked)
                        }
                    if pickerAccounts.count > 1 {
                        EditorAccountPicker(accounts: pickerAccounts, selectedId: accountId) { selectAccount($0) }
                    }
                    EditorFieldBox(label: L("transfer_note"), isFocused: focusedField == .note) {
                        TextField("", text: $note.limited(to: 2000), axis: .vertical)
                            .lineLimit(1...4)
                            .font(.system(size: 15))
                            .foregroundStyle(GFColor.textPrimary)
                            .focused($focusedField, equals: .note)
                            .accessibilityLabel(L("transfer_note"))
                    }
                    VStack(spacing: 8) {
                        EditorSectionLabel(text: L("odeme_yontemi"))
                        PaymentMethodSelector(selection: $paymentMethod)
                    }
                    if canAlsoAddToFamily { familyRow }
                    bottomButtons
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(GFColor.background.ignoresSafeArea())
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(GFColor.background, for: .navigationBar)
            .toolbar {
                // Başlık satırı (Android): solda X, ortada başlık, sağda kırmızı çöp kutusu.
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(GFColor.textPrimary)
                    }
                    .accessibilityLabel(L("kapat"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if existing != nil {
                        Button(action: deleteNow) {
                            Image(systemName: "trash").font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(GFColor.red)
                        }
                        .accessibilityLabel(L("islemi_sil"))
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(L("tamam")) { focusedField = nil }
                }
            }
            .onChange(of: focusedField) { old, new in
                // Tutar alanı bırakılınca "60.000,00" biçimine getirilir.
                if old == .amount, new != .amount { formatAmountText() }
            }
            .onChange(of: currency) { _, _ in formatAmountText() }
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
                if existing == nil { focusedField = .amount }
            }
            .sheet(item: $categorySheet) { request in
                CustomCategoryEditor(store: store, request: request) { newCategoryId, newSubId in
                    if let newCategoryId {
                        categoryId = newCategoryId
                        subCategoryId = newSubId
                    }
                }
            }
            .sheet(item: $subCategoryPicker) { request in
                SubCategoryPickerSheet(
                    store: store, type: type, categoryId: request.categoryId, selectedId: subCategoryId,
                    onSelect: { subCategoryId = $0 },
                    onDeleted: { id in if subCategoryId == id { subCategoryId = nil } }
                )
            }
            .sheet(item: $recurringSheet) { request in
                RecurringSettingsSheet(
                    type: type, currency: currency, amountText: request.amountText, draft: request.draft,
                    categoryOptions: RecurringSettings.categoryOptions(for: type, usage: categoryUsage),
                    onApply: { applyRecurring($0) }
                )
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

    /// Gelir / Gider seçici (yalnızca var olan kayıtta; Android'deki iki parçalı kutu).
    private var typeSelector: some View {
        HStack(spacing: 6) {
            typeOption(.INCOME, label: L("gelir_3"), color: GFColor.green)
            typeOption(.EXPENSE, label: L("gider_2"), color: GFColor.red)
        }
        .padding(3)
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func typeOption(_ option: TransactionType, label: String, color: Color) -> some View {
        let selected = type == option
        return Button {
            changeType(option)
        } label: {
            Text(label)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(selected ? Color.white : GFColor.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(selected ? color : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Tür değişince kategori seçimi yeni türün en çok kullanılanından başlar.
    private func changeType(_ newType: TransactionType) {
        guard newType != type else { return }
        type = newType
        categoryId = Self.mostUsedCategory(of: newType, in: store).id
        subCategoryId = nil
    }

    /// Çerçeveli tutar alanı (sağında para birimi menüsü) ve yanında "AI Fişli" ile tekrar kutucukları.
    private var amountRow: some View {
        HStack(alignment: .top, spacing: 6) {
            EditorFieldBox(label: L("tutar"), isFocused: focusedField == .amount, focusColor: accentColor, minHeight: 64) {
                HStack(spacing: 4) {
                    TextField("", text: $amountText.limited(to: 16), prompt: Text(Money.moneyInputText(0, currency: currency)))
                        .keyboardType(.decimalPad)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(GFColor.textPrimary)
                        .focused($focusedField, equals: .amount)
                        .accessibilityLabel(L("tutar"))
                    currencyMenu
                }
            }
            EditorToggleChip(label: L("ai_fisli"), symbol: "sparkles", selected: isAiScanned, accent: GFColor.accent,
                             enabled: canToggleAiScanned, onTap: { isAiScanned.toggle() })
            // Dokununca tekrar açılır/kapanır; uzun basınca "Tekrarlama ayarları" açılır.
            EditorToggleChip(label: L("sabit_tekrarlayan"), symbol: "repeat", selected: isRecurring, accent: GFColor.blue,
                             iconOnly: true, onTap: { withAnimation(.easeOut(duration: 0.15)) { isRecurring.toggle() } },
                             onLongPress: { openRecurringSettings() })
                .accessibilityAction(named: Text(L("tekrarlama_ayarlari"))) { openRecurringSettings() }
        }
    }

    private var currencyMenu: some View {
        Menu {
            ForEach(AppCurrency.byUsage) { option in
                Button("\(option.symbol)  \(option.displayName(locale: L10n.locale)) (\(option.code))") { currency = option }
            }
        } label: {
            HStack(spacing: 2) {
                Text(currency.symbol)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(GFColor.textPrimary.opacity(0.9))
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(GFColor.textSecondary)
            }
            .padding(.leading, 6)
            .padding(.vertical, 6)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .accessibilityLabel(L("para_birimini_degistir"))
    }

    /// Kategori ızgarası (Android: iki satırlı yatay ızgara, ekranda üç sütun; sonda "Ekle").
    private var categorySection: some View {
        VStack(spacing: 8) {
            EditorSectionLabel(text: L("kategori"))
            CategoryStrip(entries: categoryEntries, selectedId: categoryId,
                          selectedSubName: store.subCategoryName(subCategoryId),
                          onSelect: { selectCategory($0) },
                          onAdd: { categorySheet = .newCategory(type) },
                          onEdit: { id in categorySheet = .renameCategory(id) },
                          onDelete: { id in pendingDeletion = .renameCategory(id) })
            // Kendi kategorilerinin basılı tutunca düzenlendiği başka türlü fark edilmiyor.
            if !store.customCategories(of: type).isEmpty {
                Text(L("ozel_kategori_basili_tut"))
                    .font(.system(size: 11))
                    .foregroundStyle(GFColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Kategoriye dokununca seçilir; alt kategorisi varsa "Alt kategori seç" sayfası açılır (Android).
    /// Aynı kategoriye yeniden dokunmak seçili alt kategoriyi korur.
    private func selectCategory(_ id: String) {
        if categoryId != id { subCategoryId = nil }
        categoryId = id
        if !(store.subCategoriesByParent[id] ?? []).isEmpty {
            focusedField = nil
            subCategoryPicker = SubCategoryPickRequest(categoryId: id)
        }
    }

    /// "Aileye de ekle" satırı: simge, başlık, açıklama ve anahtar.
    private var familyRow: some View {
        Toggle(isOn: $alsoAddToFamily) {
            HStack(spacing: 10) {
                Image(systemName: "figure.2.and.child.holdinghands")
                    .font(.system(size: 17))
                    .foregroundStyle(alsoAddToFamily ? GFColor.accent : GFColor.textSecondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("fam_also_add"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(GFColor.textPrimary)
                    Text(L("fam_also_add_hint"))
                        .font(.system(size: 12))
                        .foregroundStyle(GFColor.textSecondary)
                }
            }
        }
        .tint(GFColor.accent)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// Alttaki Vazgeç (çerçeveli) ve Kaydet (gelirde yeşil, giderde kırmızı, 1,4 kat geniş).
    private var bottomButtons: some View {
        GeometryReader { geo in
            let available = max(geo.size.width - 10, 0)
            HStack(spacing: 10) {
                Button(action: cancel) {
                    Text(L("vazgec"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(GFColor.textSecondary)
                        .frame(width: available / 2.4, height: 48)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(GFColor.divider))
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Button(action: save) {
                    Text(L("kaydet"))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(isValid ? Color.white : GFColor.textSecondary)
                        .frame(width: available * 1.4 / 2.4, height: 48)
                        .background(isValid ? accentColor : GFColor.cardActive,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(!isValid)
            }
            .buttonStyle(.plain)
        }
        .frame(height: 48)
        .padding(.top, 4)
    }

    /// X (Android `handleBackOrClose`): kaydedilmemiş değişiklik varsa sorar.
    private func close() {
        if isDirty { showUnsavedWarning = true } else { dismiss() }
    }

    /// Alttaki "Vazgeç" (Android): taranan fiş kaydedilmeden kaybolmasın diye yalnızca onda sorar, diğerlerinde kapatır.
    private func cancel() {
        if prefill?.receiptImage != nil { showUnsavedWarning = true } else { dismiss() }
    }

    /// Bu türde kategori kullanım sayıları (tekrarlama penceresindeki kategori sırası için).
    private var categoryUsage: [TransactionCategory: Int] {
        var usage: [TransactionCategory: Int] = [:]
        for item in store.transactions where item.type == type { usage[item.category, default: 0] += 1 }
        return usage
    }

    /// Tekrar kutucuğuna uzun basınca: pencere düzenleyicinin o anki değerleriyle açılır.
    private func openRecurringSettings() {
        focusedField = nil
        let draftAmount = Money.parseInput(amountText)
            .map { Money.moneyInputText(Money.roundToCurrency($0, currency), currency: currency) } ?? ""
        recurringSheet = RecurringSheetRequest(
            amountText: draftAmount,
            draft: RecurringSettings.Draft(frequency: frequency, dayOfWeek: dayOfWeek, dayOfMonth: dayOfMonth,
                                           category: category, paymentMethod: paymentMethod))
    }

    /// "Uygula": tutar, sıklık, gün, kategori ve ödeme yöntemi yazılır, tekrar açılır; gün artık tarihten gelmez.
    private func applyRecurring(_ applied: RecurringSettingsSheet.Applied) {
        amountText = Money.moneyInputText(Money.roundToCurrency(applied.amount, currency), currency: currency)
        frequency = applied.draft.frequency
        dayOfWeek = applied.draft.dayOfWeek
        dayOfMonth = applied.draft.dayOfMonth
        recurringDayEdited = true
        let next = RecurringSettings.selection(
            after: applied.draft,
            current: RecurringSettings.Selection(categoryId: categoryId, subCategoryId: subCategoryId),
            currentCategory: category)
        categoryId = next.categoryId
        subCategoryId = next.subCategoryId
        paymentMethod = applied.draft.paymentMethod
        isRecurring = true
    }

    /// Düzenleyiciden silme (Android `onDelete`): onay sormadan siler; "Geri Al" çubuğu 4 sn görünür
    /// (`FinanceStore.deleteWithUndo`, CLAUDE.md "Silme onay sormaz").
    private func deleteNow() {
        if let existing { store.deleteWithUndo(ids: [existing.id]) }
        dismiss()
    }

    private func save() {
        guard let amount = parsedAmount else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Yerleşik kategoride boş başlık boş kalır; özel kategori adı kullanıcının metni olduğu için kaydedilir.
        let resolvedTitle = trimmedTitle.isEmpty ? (store.customCategory(categoryId)?.nameKey ?? "") : trimmedTitle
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

/// Tekrarlama ayarları sayfasının açılma isteği (açıldığı andaki taslakla).
private struct RecurringSheetRequest: Identifiable {
    let id = UUID()
    let amountText: String
    let draft: RecurringSettings.Draft
}

/// Kategori ızgarası (Android `LazyHorizontalGrid`): iki satır, yana kayar, ekranda üç sütun; her kutuda simge ve ad,
/// seçili kutu kategorinin rengiyle. Seçili kutuda alt kategori adı da görünür. Sonda "Ekle" kutusu;
/// kendi kategorilerinde basılı tutunca düzenle / sil.
private struct CategoryStrip: View {
    let entries: [CategoryEntry]
    let selectedId: String
    let selectedSubName: String?
    let onSelect: (String) -> Void
    let onAdd: () -> Void
    let onEdit: (String) -> Void
    let onDelete: (String) -> Void

    private static let rowHeight: CGFloat = 42
    private static let spacing: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let width = max((geo.size.width - Self.spacing * 2) / 3, 64)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: [GridItem(.fixed(Self.rowHeight), spacing: Self.spacing), GridItem(.fixed(Self.rowHeight))],
                          spacing: Self.spacing) {
                    ForEach(entries) { entry in
                        Button {
                            onSelect(entry.id)
                        } label: {
                            card(entry, width: width)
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
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(GFColor.onAccent)
                                .frame(width: 20, height: 20)
                                .background(GFColor.accent, in: Circle())
                            Text(L("ekle"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(GFColor.textPrimary)
                                .lineLimit(1)
                        }
                        .frame(width: width, height: Self.rowHeight)
                        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(GFColor.divider))
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("kategori_ekle"))
                }
            }
        }
        .frame(height: Self.rowHeight * 2 + Self.spacing)
    }

    private func card(_ entry: CategoryEntry, width: CGFloat) -> some View {
        let selected = entry.id == selectedId
        let subName = selected ? selectedSubName : nil
        return HStack(spacing: 5) {
            Image(systemName: entry.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(entry.color)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.label)
                    .font(.system(size: 11, weight: selected ? .bold : .regular))
                    .foregroundStyle(GFColor.textPrimary)
                    .lineLimit(subName == nil ? 2 : 1)
                if let subName {
                    Text(subName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(entry.color)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .frame(width: width, height: Self.rowHeight)
        .background(selected ? entry.color.opacity(0.22) : GFColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? entry.color : GFColor.divider))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
