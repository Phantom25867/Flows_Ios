import SwiftUI

extension Binding where Value == String {
    /// Metin alanını en çok [count] karaktere sınırlar (Android'deki `if (it.length <= n)` denetimi).
    func limited(to count: Int) -> Binding<String> {
        Binding(get: { wrappedValue }, set: { newValue in
            wrappedValue = newValue.count <= count ? newValue : String(newValue.prefix(count))
        })
    }
}

/// Kayıt tarihi satırı (Android `TransactionDateField`): yalnızca gün seçilir, saat korunur ve gelecek tarih verilemez.
/// Var olan kaydın tarihi ileri bir güne aitse o güne kadar izin verilir.
struct TransactionDateRow: View {
    @Binding var date: Date
    @State private var latest: Date

    init(date: Binding<Date>) {
        _date = date
        _latest = State(initialValue: max(Date(), date.wrappedValue))
    }

    var body: some View {
        DatePicker(L("tarih"), selection: $date, in: ...latest, displayedComponents: .date)
    }
}
