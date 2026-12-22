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

/// Düzenleyicideki tarih kartı (Android `TransactionDateField`): "Tarih" başlığı, takvim simgesi, gün metni
/// ("Bugün, 22 Aralık 2026" ya da "21 Aralık 2026 Pazartesi") ve kalem. Dokununca takvim açılır; yalnızca gün
/// değişir, saat korunur ve gelecek gün seçilemez (ileri tarihli kayıtta o güne kadar izin verilir).
struct TransactionDateCard: View {
    @Binding var date: Date
    @State private var latest: Date
    @State private var picking = false

    init(date: Binding<Date>) {
        _date = date
        _latest = State(initialValue: max(Date(), date.wrappedValue))
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(L("tarih"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(GFColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            Button {
                picking = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "calendar")
                        .font(.system(size: 15))
                        .foregroundStyle(GFColor.accent)
                    Text(Self.label(date))
                        .font(.system(size: 14))
                        .foregroundStyle(GFColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "pencil")
                        .font(.system(size: 13))
                        .foregroundStyle(GFColor.textSecondary)
                }
                .padding(12)
                .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(GFColor.divider))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("tarih"))
            .accessibilityValue(Self.label(date))
        }
        .sheet(isPresented: $picking) {
            NavigationStack {
                DatePicker(L("tarih"), selection: $date, in: ...latest, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(GFColor.accent)
                    .padding(.horizontal)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .navigationTitle(L("tarih"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L("tamam")) { picking = false }.bold()
                        }
                    }
            }
            .presentationDetents([.height(480), .large])
            .presentationDragIndicator(.visible)
        }
    }

    private static func label(_ date: Date) -> String {
        func format(_ template: String) -> String {
            let formatter = DateFormatter()
            formatter.locale = L10n.locale
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: date)
        }
        if Calendar.current.isDateInToday(date) { return L("bugun") + ", " + format("dMMMMy") }
        return format("dMMMMyEEEE")
    }
}
