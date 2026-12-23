import SwiftUI

/// "Kredi Kartı Harcaması" kartının tam ekran sayfası (Android `CreditCardSpendingScreen`): bu dönemde kredi kartıyla
/// yapılan giderler ve toplamı. Yalnızca gösterir; gelir, gider özeti ya da başka kategori içeriği yoktur.
struct CreditCardSpendingView: View {
    let store: FinanceStore
    let onBack: () -> Void

    var body: some View {
        let expenses = CreditCardSpending.expenses(store.displayTransactions, period: BudgetPeriod.current)
        let total = expenses.reduce(0) { $0 + $1.amount }

        GFDetailFrame(title: L("kartlarim"), onBack: onBack) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Money.format(total))
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(GFColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text(L("bu_ay_kredi_kartiyla_2"))
                            .font(.system(size: 12))
                            .foregroundStyle(GFColor.textSecondary)
                    }
                    .accessibilityElement(children: .combine)

                    if expenses.isEmpty {
                        Text(L("kart_harcama_yok"))
                            .font(.system(size: 13))
                            .foregroundStyle(GFColor.textSecondary)
                    } else {
                        ForEach(expenses) { item in
                            CardExpenseRow(item: item, categoryLabel: store.categoryDisplay(for: item).label)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
        }
    }
}

/// Bir kredi kartı gideri: başlık, "kategori · tarih" ve kırmızı tutar.
private struct CardExpenseRow: View {
    let item: TransactionItem
    let categoryLabel: String

    var body: some View {
        let title = item.title.trimmingCharacters(in: .whitespaces).isEmpty ? categoryLabel : item.title
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(GFColor.textPrimary)
                    .lineLimit(1)
                Text("\(categoryLabel) · \(Self.dateText(item.timestampMillis))")
                    .font(.system(size: 11))
                    .foregroundStyle(GFColor.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Money.format(item.amount))
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(GFColor.red)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// Android `formatLocalized("yMMMd", …)`: uygulama dilinde kısa tarih.
    private static func dateText(_ millis: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.setLocalizedDateFormatFromTemplate("yMMMd")
        return formatter.string(from: Date(millis: millis))
    }
}
