import Foundation

/// Aile bütçesinin saf modelleri ve Firestore dönüşümleri (Android `FamilyModels.kt` karşılığı;
/// Firebase ve SwiftUI bağımlılığı yok, birim testli).
///
/// Alanlar ve sınırlar Flows_Web deposundaki `docs/veri-modeli.md` → "Aile bütçesi" ve
/// `firestore.rules` (match /households, /invites) ile birebir aynıdır:
/// - `households/{hid}`: ad, yönetici, üyeler (en çok 6), üye adları, ailenin para birimi, isteğe bağlı ortak
///   dönem başlangıç günü (`periodStartDay`, 1-28; yalnızca yönetici yazar), ayrılan / çıkarılan üyelerin adları
///   (`formerNames`, en çok 50; yalnızca ayrılma / çıkarma yazımında eklenir)
/// - `households/{hid}/transactions/{txId}`: kişisel işlem alanları + `createdBy`; hesap her zaman `"family"`,
///   kategori yalnızca yerleşik kategori (alt kategori yalnızca yerleşik alt kategori), transfer yok;
///   kaydı yalnızca ekleyen ya da yönetici düzenler / siler
/// - `households/{hid}/budget/current`: aile limitleri (ailenin para biriminde), birikim alanları 0; yalnızca
///   yönetici yazar ve siler
/// - `invites/{code}`: 6 karakterlik davet kodu, en çok 7 gün geçerli
///
/// `updatedAt` (sunucu zaman damgası) ve `FieldValue` kullanan güncellemeler `Data/FamilyRepository.swift` içindedir.
enum FamilyModels {
    static let maxMembers = 6
    static let familyAccountId = "family"
    static let maxNameLength = 60
    static let maxMemberNameLength = 100
    /// Kurallardaki sınır: en çok 50 eski üye adı saklanır.
    static let maxFormerNames = 50

    static let inviteLength = 6
    /// Davet kodu alfabesi: `A–Z` ve `2–9`; karışan `0 O 1 I L` yok (kurallar: `^[A-HJKMNP-Z2-9]{6}$`).
    static let inviteAlphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    /// Kurallar en çok 7 gün kabul eder; cihaz saati biraz ileride olsa da reddedilmesin diye pay bırakılır.
    static let inviteValidityMillis: Int64 = 7 * 24 * 60 * 60 * 1000 - 10 * 60 * 1000

    /// Aile işlemlerinde kullanılabilen yerleşik gider kategorileri (uygulamadaki sırayla).
    static let expenseCategoryIds = [
        "exp_dining", "exp_housing", "exp_transport", "exp_shopping", "exp_subscriptions",
        "exp_health", "exp_lifestyle", "exp_finance", "exp_family", "exp_general"
    ]

    /// Aile işlemlerinde kullanılabilen yerleşik gelir kategorileri.
    static let incomeCategoryIds = [
        "inc_salary", "inc_business", "inc_investments", "inc_rental", "inc_digital", "inc_benefits", "inc_other"
    ]

    static let fallbackExpenseCategory = "exp_general"
    static let fallbackIncomeCategory = "inc_other"

    private static func isCurrencyCode(_ value: String) -> Bool {
        value.count == 3 && value.allSatisfy { $0.isASCII && $0.isUppercase && $0.isLetter }
    }

    // MARK: Aile belgesi

    struct Household: Equatable, Sendable {
        var id: String
        var name: String
        var ownerUid: String
        var memberUids: [String]
        var memberNames: [String: String]
        var mainCurrency: String
        var joinCode: String?
        var createdAt: Int64
        /// Ailenin ortak bütçe dönemi başlangıç günü (1-28); eski ailelerde yok (nil).
        var periodStartDay: Int? = nil
        /// Ayrılan ya da çıkarılan üyelerin adları (uid → ad): eklediği kayıtlarda adı görünmeye devam eder.
        var formerNames: [String: String] = [:]

        var isFull: Bool { memberUids.count >= FamilyModels.maxMembers }

        func isOwner(_ uid: String) -> Bool { ownerUid == uid }

        /// Aile hesaplarında kullanılacak dönem başlangıç günü: ailenin günü, yoksa üyenin kişisel günü.
        func effectivePeriodStartDay(personal: Int) -> Int {
            periodStartDay ?? FamilyModels.clampPeriodStartDay(personal)
        }

        /// Kaydı yalnızca ekleyen üye ya da yönetici düzenleyip silebilir (kurallarla aynı).
        func canEdit(_ tx: FamilyTransaction, by uid: String) -> Bool {
            tx.createdBy == uid || isOwner(uid)
        }

        func isMember(_ uid: String) -> Bool { memberUids.contains(uid) }

        /// Aile limitlerini yalnızca yönetici değiştirir ve siler (kurallar da böyle).
        func canEditLimits(by uid: String) -> Bool { isOwner(uid) }

        /// Kaydı ekleyenin görünen adı: üyenin adı; adı olmayan üyede "Üye"; ayrılmış üyede saklanan adıyla
        /// "Cem (eski üye)", adı saklanmadıysa "Eski üye".
        func displayName(of uid: String) -> String {
            if let name = memberNames[uid]?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
            if isMember(uid) { return L("fam_unnamed_member") }
            if let former = formerNames[uid]?.trimmingCharacters(in: .whitespacesAndNewlines), !former.isEmpty {
                return L("fam_former_named", former)
            }
            return L("fam_former_member")
        }

        /// Üyenin görünen adı; ayrılmış üyede ya da ad yoksa nil.
        func nameOf(_ uid: String) -> String? {
            guard memberUids.contains(uid), let name = memberNames[uid],
                  !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return name
        }

        /// Yönetici ayrılırken yöneticiliği alacak üye: kalanların en eskisi. `memberUids` katılma
        /// sırasıyla tutulur (`arrayUnion` sona ekler), bu yüzden listedeki ilk diğer üye en eskisidir.
        func successor(for uid: String) -> String? { memberUids.first { $0 != uid } }
    }

    static func household(id docId: String, _ d: [String: Any]) -> Household? {
        guard let name = CloudModels.nonEmpty(d["name"]),
              let owner = CloudModels.nonEmpty(d["ownerUid"]) else { return nil }
        var members: [String] = []
        for case let uid as String in (d["memberUids"] as? [Any]) ?? [] where !members.contains(uid) {
            members.append(uid)
        }
        guard !members.isEmpty else { return nil }
        let names = stringMap(d["memberNames"])
        let currency = CloudModels.string(d["mainCurrency"]).flatMap { isCurrencyCode($0) ? $0 : nil } ?? "TRY"
        return Household(
            id: docId,
            name: name,
            ownerUid: owner,
            memberUids: members,
            memberNames: names,
            mainCurrency: currency,
            joinCode: CloudModels.nonEmpty(d["joinCode"]),
            createdAt: CloudModels.int64(d["createdAt"]) ?? 0,
            periodStartDay: periodStartDay(from: d["periodStartDay"]),
            formerNames: stringMap(d["formerNames"])
        )
    }

    /// Yalnızca metin değerleri alınır (bozuk ya da başka türdeki değerler atlanır).
    private static func stringMap(_ value: Any?) -> [String: String] {
        var out: [String: String] = [:]
        for (key, item) in (value as? [String: Any]) ?? [:] {
            if let text = item as? String { out[key] = text }
        }
        return out
    }

    /// Ayrılırken ya da çıkarılırken saklanacak eski üye adı (kırpılmış, en çok 100 karakter); adı yoksa ya da
    /// 50 ad dolduysa (bu üye zaten listede değilse) nil. Hesap silinirken çağrılmaz, ad saklanmaz.
    static func formerNameToKeep(_ household: Household, uid: String) -> String? {
        let name = cleanMemberName(household.memberNames[uid] ?? "")
        guard !name.isEmpty else { return nil }
        if household.formerNames[uid] == nil && household.formerNames.count >= maxFormerNames { return nil }
        return name
    }

    /// `updateData` ile eski üye adını yazmak için alan yolu (`formerNames.<uid>`).
    static func formerNameField(_ uid: String) -> String { "formerNames.\(uid)" }

    /// Ailenin dönem başlangıç günü: 1-28 dışında ya da sayı değilse nil (üyenin kişisel günü kullanılır).
    static func periodStartDay(from value: Any?) -> Int? {
        guard let day = CloudModels.int(value), (1...28).contains(day) else { return nil }
        return day
    }

    static func clampPeriodStartDay(_ day: Int) -> Int { min(max(day, 1), 28) }

    /// Yöneticinin dönem başlangıç gününü değiştirmesi: yalnızca bu alan (`updatedAt` / `updatedBy` yazımda eklenir).
    static func periodStartDayUpdate(_ day: Int) -> [String: Any] {
        ["periodStartDay": clampPeriodStartDay(day)]
    }

    static func cleanFamilyName(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength))
    }

    static func cleanMemberName(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxMemberNameLength))
    }

    /// Yeni aile belgesi: kuran kişi tek üye ve yöneticidir, `joinCode` yazılmaz (kurallar oluştururken
    /// reddeder). Dönem başlangıç günü kurucunun kişisel günüdür (1-28). `updatedAt` yazım sırasında eklenir.
    static func newHouseholdMap(id: String, name: String, ownerUid: String, ownerName: String,
                                mainCurrency: String, createdAt: Int64, periodStartDay: Int? = nil) -> [String: Any] {
        let clean = cleanFamilyName(name)
        let currency = mainCurrency.uppercased()
        var map: [String: Any] = [
            "id": id,
            "name": clean.isEmpty ? "?" : clean,
            "ownerUid": ownerUid,
            "memberUids": [ownerUid],
            "memberNames": [ownerUid: cleanMemberName(ownerName)],
            "mainCurrency": isCurrencyCode(currency) ? currency : "TRY",
            "createdAt": max(createdAt, 0),
            "updatedBy": CloudModels.source
        ]
        if let periodStartDay { map["periodStartDay"] = clampPeriodStartDay(periodStartDay) }
        return map
    }

    /// `updateData` ile tek üyenin adını yazmak/silmek için alan yolu (`memberNames.<uid>`).
    static func memberNameField(_ uid: String) -> String { "memberNames.\(uid)" }

    // MARK: Aile işlemleri

    /// Aile işlemi: kişisel işlem alanları + ekleyen üyenin uid'i.
    struct FamilyTransaction: Equatable, Identifiable {
        var item: TransactionItem
        var createdBy: String

        var id: String { item.id }
    }

    static func isBuiltInCategory(_ categoryId: String, type: TransactionType) -> Bool {
        switch type {
        case .EXPENSE: return expenseCategoryIds.contains(categoryId)
        case .INCOME: return incomeCategoryIds.contains(categoryId)
        case .TRANSFER: return false
        }
    }

    /// Kategorinin yerleşik alt kategorisi mi (kimlik `<kategori>_<anahtar>`, `DefaultCategories`)?
    /// Kullanıcının eklediği alt kategoriler (`custom_sub_...`) aile alanına taşınmaz.
    static func isBuiltInSubCategory(_ subCategoryId: String?, of categoryId: String) -> Bool {
        guard let subCategoryId, let seed = DefaultCategories.seed(for: categoryId) else { return false }
        return seed.subCategories.contains { "\(categoryId)_\($0.key)" == subCategoryId }
    }

    /// Aile kaydında kullanılacak kategori ve alt kategori: yerleşik kategori (ve onun yerleşik alt
    /// kategorisi) aynen kalır; özel kategori giderde "exp_general", gelirde "inc_other" olur, alt kategori boşalır.
    static func familyCategory(categoryId: String, subCategoryId: String?,
                               type: TransactionType) -> (categoryId: String, subCategoryId: String?) {
        guard isBuiltInCategory(categoryId, type: type) else {
            return (type == .INCOME ? fallbackIncomeCategory : fallbackExpenseCategory, nil)
        }
        return (categoryId, isBuiltInSubCategory(subCategoryId, of: categoryId) ? subCategoryId : nil)
    }

    /// Kaydı aile alanının kurallarına getirir: transfer gidere çevrilir, hesap `"family"` olur,
    /// yerleşik olmayan kategori "Diğer"e düşer, yerleşik olmayan (ya da kategoriye ait olmayan) alt kategori
    /// ve transfer alanları boşaltılır, fiş yolu (cihaza özel) atılır.
    static func normalize(_ item: TransactionItem) -> TransactionItem {
        var copy = item
        let type: TransactionType = item.type == .TRANSFER ? .EXPENSE : item.type
        let resolved = familyCategory(categoryId: item.categoryId, subCategoryId: item.subCategoryId, type: type)
        let categoryId = resolved.categoryId
        copy.type = type
        copy.categoryId = categoryId
        copy.category = TransactionCategory.fromId(categoryId) ?? .fallback(for: type)
        copy.subCategoryId = resolved.subCategoryId
        copy.accountId = familyAccountId
        copy.receiptUri = nil
        copy.transferToAccountId = nil
        copy.transferToAmount = nil
        copy.originalAmount = nil
        return copy
    }

    /// "Aileye de ekle": kişisel gelir / gider kaydının aileye yazılacak yeni kimlikli kopyası (transferde nil).
    /// Başlık, tutar, para birimi, tür, tarih, not ve ödeme yöntemi aynı kalır; hesap `"family"`, tekrarlama
    /// ve yapay zekâ işareti kapalı (sonraki tekrarlar aileye gitmez), kategori [familyCategory] ile.
    static func familyCopy(of item: TransactionItem, id: String = UUID().uuidString) -> TransactionItem? {
        guard item.type == .EXPENSE || item.type == .INCOME else { return nil }
        let resolved = familyCategory(categoryId: item.categoryId, subCategoryId: item.subCategoryId, type: item.type)
        return TransactionItem(
            id: id,
            title: item.title,
            amount: item.amount,
            type: item.type,
            category: TransactionCategory.fromId(resolved.categoryId) ?? .fallback(for: item.type),
            paymentMethod: item.paymentMethod,
            timestampMillis: item.timestampMillis,
            isAiScanned: false,
            isRecurring: false,
            note: item.note,
            recurringId: nil,
            categoryId: resolved.categoryId,
            subCategoryId: resolved.subCategoryId,
            currencyCode: item.currencyCode,
            accountId: familyAccountId
        )
    }

    static func transactionToMap(_ tx: FamilyTransaction) -> [String: Any] {
        var map = CloudTransaction(item: normalize(tx.item)).toMap()
        map["createdBy"] = tx.createdBy
        return map
    }

    /// Bozuk belge ya da (aile alanında olmaması gereken) transfer nil döner.
    static func transaction(id docId: String, _ d: [String: Any]) -> FamilyTransaction? {
        guard let cloud = CloudTransaction.from(id: docId, d), cloud.type != TransactionType.TRANSFER.rawValue else { return nil }
        return FamilyTransaction(item: normalize(cloud.item(receiptUri: nil)), createdBy: CloudModels.string(d["createdBy"]) ?? "")
    }

    // MARK: Aile limitleri

    /// Limit belgesi: yalnızca yerleşik gider kategorileri; aile birikimi kullanılmaz (0).
    static func budgetToMap(_ categoryLimits: [String: Double]) -> [String: Any] {
        CloudBudget(categoryLimits: categoryLimits.filter { expenseCategoryIds.contains($0.key) },
                    savingsTarget: 0, savingsCurrent: 0).toMap()
    }

    static func limits(from d: [String: Any]?) -> [String: Double] {
        guard let d else { return [:] }
        return CloudBudget.from(d).categoryLimits.filter { expenseCategoryIds.contains($0.key) }
    }

    // MARK: CSV dışa aktarma

    /// Aile kayıtlarının CSV metni (ilk satır başlık). Aile kayıtları yedeğe girmediği için her üye kendi
    /// kopyasını indirebilir. Web `familyCsv` ile aynı biçim: `;` ayraçlı, her alan çift tırnak içinde
    /// (içteki tırnaklar ikilenir), satırlar `\n` ile ayrılır; tarihe göre eskiden yeniye, tarih yerel saatle
    /// YYYY-MM-DD, tutar virgüllü ve binlik ayraçsız ("12,5"). Dosyaya yazarken UTF-8 BOM eklenir (Excel).
    static func csv(household: Household, transactions: [FamilyTransaction], timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let header = [L("tarih"), L("tur"), L("baslik"), L("kategori"), L("alt_kategori_adi"), L("tutar"),
                      L("acc_currency"), L("fam_tx_note"), L("fam_csv_added_by")]
        let sorted = transactions.enumerated()
            .sorted { a, b in
                a.element.item.timestampMillis != b.element.item.timestampMillis
                    ? a.element.item.timestampMillis < b.element.item.timestampMillis
                    : a.offset < b.offset
            }
            .map(\.element)
        var rows: [[String]] = [header]
        for tx in sorted {
            let item = tx.item
            let currency = item.currencyCode.isEmpty ? household.mainCurrency : item.currencyCode
            rows.append([
                csvDate(item.timestampMillis, calendar: calendar),
                item.type == .INCOME ? L("gelir") : L("gider"),
                TransactionTitle.shown(item.title, categoryLabel: TransactionCategory.fromId(item.categoryId)?.label ?? L(item.categoryId)),
                TransactionCategory.fromId(item.categoryId)?.label ?? L(item.categoryId),
                item.subCategoryId.map { L($0) } ?? "",
                csvAmount(item.amount),
                currency,
                item.note,
                household.displayName(of: tx.createdBy)
            ])
        }
        return rows.map { row in row.map(csvQuote).joined(separator: ";") }.joined(separator: "\n")
    }

    /// Her alan çift tırnak içine alınır, içteki tırnaklar ikilenir: `A "B"` → `"A ""B"""`.
    private static func csvQuote(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    /// Dışa aktarılan dosyanın adı: `flows-aile-YYYY-MM-DD.csv` (yerel tarih).
    static func csvFileName(now: Date = Date(), timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return "flows-aile-\(csvDate(now.millis, calendar: calendar)).csv"
    }

    private static func csvDate(_ millis: Int64, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: Date(millis: millis))
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Ondalık ayraç virgül, binlik ayraç yok, gereksiz sıfır yok: 12.5 → "12,5", 1000 → "1000".
    static func csvAmount(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.decimalSeparator = ","
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 8
        return formatter.string(from: NSNumber(value: amount)) ?? String(amount).replacingOccurrences(of: ".", with: ",")
    }

    // MARK: Davet kodları

    struct Invite: Equatable, Sendable {
        var code: String
        var householdId: String
        var createdBy: String
        var createdAt: Int64
        var expiresAt: Int64

        func isValid(now: Int64) -> Bool { expiresAt > now }
    }

    static func generateInviteCode() -> String {
        var generator = SystemRandomNumberGenerator()
        return generateInviteCode(using: &generator)
    }

    static func generateInviteCode<G: RandomNumberGenerator>(using generator: inout G) -> String {
        String((0..<inviteLength).map { _ in inviteAlphabet[Int.random(in: 0..<inviteAlphabet.count, using: &generator)] })
    }

    static func isValidInviteCode(_ code: String) -> Bool {
        code.count == inviteLength && code.allSatisfy { inviteAlphabet.contains($0) }
    }

    /// Kullanıcının yazdığı kodu sadeleştirir: boşluk ve tireler atılır, büyük harfe çevrilir.
    static func normalizeInviteCode(_ input: String) -> String {
        String(input.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(inviteLength))
    }

    static func newInvite(code: String, householdId: String, createdBy: String, now: Int64) -> Invite {
        Invite(code: code, householdId: householdId, createdBy: createdBy, createdAt: now, expiresAt: now + inviteValidityMillis)
    }

    /// Davet belgesi; kurallar bu beş alan dışında alan kabul etmez (`updatedAt` yok).
    static func inviteToMap(_ invite: Invite) -> [String: Any] {
        [
            "code": invite.code,
            "householdId": invite.householdId,
            "createdBy": invite.createdBy,
            "createdAt": invite.createdAt,
            "expiresAt": invite.expiresAt
        ]
    }

    static func invite(code docId: String, _ d: [String: Any]) -> Invite? {
        guard let householdId = CloudModels.nonEmpty(d["householdId"]),
              let expiresAt = CloudModels.int64(d["expiresAt"]) else { return nil }
        return Invite(code: docId, householdId: householdId, createdBy: CloudModels.string(d["createdBy"]) ?? "",
                      createdAt: CloudModels.int64(d["createdAt"]) ?? 0, expiresAt: expiresAt)
    }

    // MARK: Özet

    struct MemberTotal: Equatable {
        var uid: String
        /// Ayrılmış üyede nil ("Eski üye" yazılır).
        var name: String?
        var isCurrentMember: Bool
        var expense: Double
        var income: Double
    }

    struct CategoryTotal: Equatable {
        var categoryId: String
        var spent: Double
        var limit: Double?

        /// Harcamanın limite oranı; limit yoksa nil.
        var ratio: Double? { limit.flatMap { $0 > 0 ? spent / $0 : nil } }
    }

    struct Summary: Equatable {
        var currency: String
        var income: Double
        var expense: Double
        var members: [MemberTotal]
        var categories: [CategoryTotal]
        /// Kuru bulunamadığı için toplama girmeyen kayıt sayısı.
        var unconvertedCount: Int

        var totalLimit: Double { categories.reduce(0) { $0 + ($1.limit ?? 0) } }
    }

    /// Bu bütçe döneminin aile özeti, ailenin para biriminde.
    ///
    /// [periodOf] bir anın ait olduğu bütçe dönemini verir (uygulamada `BudgetPeriod.yearMonth(of:)`,
    /// bütçe başlangıç gününe göre kayar). Yalnızca gelir / gider sayılır. Üyeler `memberUids` sırasıyla
    /// (harcamasız üyeler de) gelir, ardından ayrılmış üyelerin kayıtları. Kategoriler: harcaması ya da
    /// limiti olan yerleşik gider kategorileri, harcamaya göre çoktan aza.
    static func summarize(
        transactions: [FamilyTransaction],
        household: Household,
        limits: [String: Double],
        rates: ExchangeRates?,
        period: YearMonth,
        periodOf: (Int64) -> YearMonth
    ) -> Summary {
        let currency = household.mainCurrency
        var income = 0.0
        var expense = 0.0
        var unconverted = 0
        var memberExpense: [String: Double] = [:]
        var memberIncome: [String: Double] = [:]
        var memberOrder: [String] = []
        var categorySpent: [String: Double] = [:]

        for tx in transactions {
            let e = tx.item
            guard e.type == .INCOME || e.type == .EXPENSE, periodOf(e.timestampMillis) == period else { continue }
            let amount: Double? = e.currencyCode.caseInsensitiveCompare(currency) == .orderedSame
                ? e.amount
                : rates?.convert(e.amount, from: e.currencyCode, to: currency)
            guard let amount, amount.isFinite else {
                unconverted += 1
                continue
            }
            if !memberOrder.contains(tx.createdBy) { memberOrder.append(tx.createdBy) }
            if e.type == .EXPENSE {
                expense += amount
                memberExpense[tx.createdBy, default: 0] += amount
                categorySpent[e.categoryId, default: 0] += amount
            } else {
                income += amount
                memberIncome[tx.createdBy, default: 0] += amount
            }
        }

        let current = household.memberUids.map { uid in
            MemberTotal(uid: uid, name: household.nameOf(uid), isCurrentMember: true,
                        expense: memberExpense[uid] ?? 0, income: memberIncome[uid] ?? 0)
        }
        let former = memberOrder
            .filter { !household.memberUids.contains($0) }
            .map { uid in
                MemberTotal(uid: uid, name: nil, isCurrentMember: false,
                            expense: memberExpense[uid] ?? 0, income: memberIncome[uid] ?? 0)
            }
            .enumerated()
            .sorted { $0.element.expense != $1.element.expense ? $0.element.expense > $1.element.expense : $0.offset < $1.offset }
            .map(\.element)

        let validLimits = limits.filter { expenseCategoryIds.contains($0.key) && $0.value.isFinite && $0.value > 0 }
        func order(_ id: String) -> Int { expenseCategoryIds.firstIndex(of: id) ?? Int.max }
        let ids = Set(categorySpent.keys).union(validLimits.keys)
        let categories = ids
            .map { CategoryTotal(categoryId: $0, spent: categorySpent[$0] ?? 0, limit: validLimits[$0]) }
            .sorted { a, b in
                if a.spent != b.spent { return a.spent > b.spent }
                if order(a.categoryId) != order(b.categoryId) { return order(a.categoryId) < order(b.categoryId) }
                return a.categoryId < b.categoryId
            }

        return Summary(currency: currency, income: income, expense: expense,
                       members: current + former, categories: categories, unconvertedCount: unconverted)
    }
}
