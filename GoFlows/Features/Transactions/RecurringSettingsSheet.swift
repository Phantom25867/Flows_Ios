import SwiftUI

/// "Tekrarlama ayarları" sayfası (Android `TransactionEditorSheet`, tekrar kutucuğuna uzun basınca açılan pencere):
/// tutar, sıklık (günlük / haftalık / aylık), tekerlekte gün, kategori, ödeme yöntemi; "Uygula" düzenleyiciye yazar
/// ve tekrarı açar. Kurallar `Domain/RecurringSettings.swift`'tedir.
struct RecurringSettingsSheet: View {
    /// "Uygula"da düzenleyiciye dönen değerler.
    struct Applied {
        let amount: Double
        let draft: RecurringSettings.Draft
    }

    let type: TransactionType
    let currency: AppCurrency
    let categoryOptions: [TransactionCategory]
    let onApply: (Applied) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var amountText: String
    @State private var draft: RecurringSettings.Draft
    @FocusState private var amountFocused: Bool

    init(type: TransactionType, currency: AppCurrency, amountText: String, draft: RecurringSettings.Draft,
         categoryOptions: [TransactionCategory], onApply: @escaping (Applied) -> Void) {
        self.type = type
        self.currency = currency
        self.categoryOptions = categoryOptions
        self.onApply = onApply
        _amountText = State(initialValue: amountText)
        _draft = State(initialValue: draft)
    }

    private var accent: Color { type == .INCOME ? GFColor.green : GFColor.red }
    private var parsedAmount: Double? { Money.parseInput(amountText) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    amountField
                    frequencyChips
                    if draft.frequency != .DAILY { dayWheel }
                    categoryMenu
                    VStack(spacing: 8) {
                        EditorSectionLabel(text: L("odeme_yontemi"))
                        PaymentMethodSelector(selection: $draft.paymentMethod, stacked: true)
                    }
                    buttons
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(GFColor.card.ignoresSafeArea())
            .navigationTitle(L("tekrarlama_ayarlari"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(L("tamam")) { amountFocused = false }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var amountField: some View {
        EditorFieldBox(label: L("tutar"), isFocused: amountFocused, focusColor: accent, minHeight: 64) {
            HStack(spacing: 6) {
                Text(currency.symbol)
                    .font(.system(size: 20))
                    .foregroundStyle(GFColor.textSecondary)
                TextField("", text: $amountText.limited(to: 16))
                    .keyboardType(.decimalPad)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(GFColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .focused($amountFocused)
                    .accessibilityLabel(L("tutar"))
            }
        }
    }

    private var frequencyChips: some View {
        HStack(spacing: 6) {
            ForEach(RecurringFrequency.allCases, id: \.self) { frequency in
                let selected = draft.frequency == frequency
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { draft.frequency = frequency }
                } label: {
                    Text(frequency.label)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? GFColor.textPrimary : GFColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(selected ? accent.opacity(0.22) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(selected ? accent.opacity(0.6) : GFColor.divider))
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    /// Android'deki gün tekerleği: haftalıkta hafta günleri, aylıkta 1–31.
    private var dayWheel: some View {
        Group {
            if draft.frequency == .WEEKLY {
                Picker(L("ios_repeat_day"), selection: $draft.dayOfWeek) {
                    ForEach(1...7, id: \.self) { day in
                        Text(Self.weekdayName(day)).tag(day)
                    }
                }
            } else {
                Picker(L("ios_repeat_day"), selection: $draft.dayOfMonth) {
                    ForEach(1...31, id: \.self) { day in
                        Text("\(day)").tag(day)
                    }
                }
            }
        }
        .pickerStyle(.wheel)
        .frame(height: 144)
        .frame(maxWidth: .infinity)
        .clipped()
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var categoryMenu: some View {
        Menu {
            ForEach(categoryOptions) { option in
                Button {
                    draft.category = option
                } label: {
                    Label(option.label, systemImage: option == draft.category ? "checkmark" : option.symbol)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: draft.category.symbol)
                    .foregroundStyle(draft.category.color)
                Text(draft.category.label)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(GFColor.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(GFColor.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(draft.category.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(draft.category.color))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel(L("kategori"))
        .accessibilityValue(draft.category.label)
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Spacer()
            Button(L("vazgec")) { dismiss() }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(GFColor.textSecondary)
                .padding(.horizontal, 12)
                .frame(height: 44)
            Button(L("uygula")) {
                guard let amount = parsedAmount else { return }
                onApply(Applied(amount: amount, draft: draft))
                dismiss()
            }
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(parsedAmount != nil ? accent : GFColor.textSecondary.opacity(0.5))
            .padding(.horizontal, 12)
            .frame(height: 44)
            .disabled(parsedAmount == nil)
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    private static func weekdayName(_ day: Int) -> String {
        var calendar = Calendar.current
        calendar.locale = L10n.locale
        let symbols = calendar.weekdaySymbols
        return symbols.indices.contains(day - 1) ? symbols[day - 1] : "\(day)"
    }
}
