import Foundation

/// Kayıt kuralları (Android `saveTransaction`): saklanmadan önce tutar, kategori, transfer ve tekrar alanları düzeltilir.
enum TransactionRules {
    struct Prepared: Equatable {
        let item: TransactionItem
        /// Tekrar kapatıldıysa sonlandırılacak plan: bu `recurringId`'yi taşıyan bütün kayıtların tekrarı kapanır.
        let stoppedRecurringId: String?
    }

    /// Kaydedilecek hâli; kural dışı kayıtta (sıfır tutar, aynı hesaba transfer) nil döner.
    static func prepare(_ item: TransactionItem, existing: [TransactionItem]) -> Prepared? {
        guard let amount = normalizedAmount(item.originalAmount ?? item.amount) else { return nil }
        let isTransfer = item.type == .TRANSFER
        var transferAmount: Double?
        if isTransfer {
            // Transferin iki ucu da geçerli ve farklı hesap olmalı; alınan tutar hedef birimde saklanır.
            guard let target = item.transferToAccountId, !target.isEmpty, target != item.accountId,
                  let received = normalizedAmount(item.transferToAmount ?? amount) else { return nil }
            transferAmount = received
        }

        let old = existing.first { $0.id == item.id }
        let stopped: String? = item.isRecurring ? nil : nonBlank(item.recurringId ?? old?.recurringId)
        let category = item.category.defaultType == item.type ? item.category : .fallback(for: item.type)
        let recurring = item.isRecurring && !isTransfer

        var safe = item
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Boş başlık boş kalır; gösterilirken güncel dildeki kategori adı kullanılır (TransactionTitle).
        safe.title = title
        safe.amount = amount
        safe.originalAmount = nil
        safe.category = category
        safe.categoryId = isTransfer ? TransactionCategory.TRANSFER.id : item.categoryId
        safe.subCategoryId = isTransfer ? nil : item.subCategoryId
        safe.isRecurring = recurring
        safe.recurringId = recurring ? (nonBlank(item.recurringId) ?? item.id) : nil
        safe.transferToAccountId = isTransfer ? item.transferToAccountId : nil
        safe.transferToAmount = transferAmount
        return Prepared(item: safe, stoppedRecurringId: stopped)
    }

    private static func normalizedAmount(_ value: Double) -> Double? {
        guard value.isFinite else { return nil }
        let rounded = Money.round(value)
        return rounded > 0 ? rounded : nil
    }

    private static func nonBlank(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return text
    }
}

/// Ana para birimi değişince kayıtların bugünkü kurla kalıcı çevrilmesi (Android `applyMainCurrencyChange`).
/// Yalnızca eski ana birimdeki hesaplar yeni birime geçer; döviz hesapları ve onlardaki kayıtlar kendi biriminde kalır.
struct MainCurrencyChange {
    let from: AppCurrency
    let to: AppCurrency
    let rates: ExchangeRates

    /// Limit, birikim ve katkılar yuvarlanmadan çevrilir: TL → € → TL gidiş-dönüşünde kuruş sapması oluşmaz.
    func setting(_ value: Double) -> Double {
        rates.convert(value, from: from.code, to: to.code) ?? value
    }

    func isConverted(accountCurrency: String) -> Bool {
        accountCurrency.caseInsensitiveCompare(from.code) == .orderedSame
    }

    /// Eski ana birimdeki tutarın (açılış bakiyesi, hesaba giren transfer, yatırım nakdi) yuvarlanmış karşılığı.
    func money(_ value: Double, from code: String? = nil) -> Double? {
        rates.convert(value, from: code ?? from.code, to: to.code).map { Money.roundToCurrency($0, to) }
    }

    /// Kaydın çevrilmiş hâli; değişmiyorsa aynen döner. Transferde iki uç ayrı ayrı ele alınır.
    func transaction(_ item: TransactionItem, convertedAccounts: Set<String>) -> TransactionItem {
        var copy = item
        if convertedAccounts.contains(item.accountId), item.currencyCode.caseInsensitiveCompare(to.code) != .orderedSame,
           let converted = money(item.amount, from: item.currencyCode) {
            copy.amount = converted
            copy.currencyCode = to.code
        }
        if item.type == .TRANSFER, let target = item.transferToAccountId, convertedAccounts.contains(target),
           let received = item.transferToAmount, let converted = money(received) {
            copy.transferToAmount = converted
        }
        return copy
    }
}
