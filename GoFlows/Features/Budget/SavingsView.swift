import SwiftUI

/// Birikim ekranı (Android `SavingsScreen`): Genel Bakış'taki Birikim ve Finansal Hedefler kartlarından tam ekran açılır.
/// Yalnızca birikim hedefi, birikim ekleme ve birikim geçmişi. Her ekleme "ana bütçeden düşülsün mü?" diye sorar.
struct SavingsView: View {
    let store: FinanceStore
    let onBack: () -> Void

    @State private var showTargetEditor = false
    @State private var showAmountEditor = false
    /// Tutar penceresinde onaylanan tutar; pencere kapanınca kaynak sorusuna geçer.
    @State private var confirmedAmount: Double?
    /// Önce tutar sorulur, sonra "bütçeden düşülsün mü" sorusu gelir (Android `pendingAmount`).
    @State private var pendingAmount: Double?
    @State private var toast: String?

    var body: some View {
        let current = store.savingsCurrent
        let target = store.savingsTarget
        // Harcanabilir tutar Bütçe ekranıyla aynı hesaptan (bu dönem).
        let boost = SavingsBoost.suggested(safeToSpend: store.snapshot().safeToSpend, current: current, target: target)
        let history = store.savingsContributions.sorted { $0.timestampMillis > $1.timestampMillis }

        GFDetailFrame(title: L("birikim"), onBack: onBack) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    SavingsGoalCard(current: current, target: target, suggestedBoost: boost,
                                    onBoost: { pendingAmount = $0 }, onEdit: { showTargetEditor = true })

                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            showAmountEditor = true
                        } label: {
                            Label(L("birikim_ekle_btn"), systemImage: "plus")
                                .font(.system(size: 15, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(GFColor.accent.opacity(0.2), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(GFColor.accent)
                        .disabled(target <= 0)
                        .opacity(target > 0 ? 1 : 0.45)
                        if target <= 0 {
                            Text(L("birikim_once_hedef"))
                                .font(.system(size: 12))
                                .foregroundStyle(GFColor.textSecondary)
                        }
                    }

                    Text(L("birikim_gecmisi"))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(GFColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)

                    if history.isEmpty {
                        Text(L("birikim_gecmisi_bos"))
                            .font(.system(size: 13))
                            .foregroundStyle(GFColor.textSecondary)
                    } else {
                        ForEach(history) { contribution in
                            SavingsHistoryRow(contribution: contribution)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
        }
        .sheet(isPresented: $showTargetEditor) {
            SavingsEditor(store: store).presentationDetents([.medium])
        }
        .sheet(isPresented: $showAmountEditor, onDismiss: {
            // Kaynak sorusu, tutar penceresi tamamen kapandıktan sonra açılır.
            guard let amount = confirmedAmount else { return }
            confirmedAmount = nil
            pendingAmount = amount
        }) {
            SavingsAmountEditor { confirmedAmount = $0 }
                .presentationDetents([.medium])
        }
        .alert(L("birikim_kaynak_sor"), isPresented: Binding(get: { pendingAmount != nil },
                                                             set: { if !$0 { pendingAmount = nil } }),
               presenting: pendingAmount) { amount in
            Button(L("birikim_kaynak_butce")) { add(amount, fromBudget: true) }
            Button(L("birikim_kaynak_disari")) { add(amount, fromBudget: false) }
            Button(L("vazgec"), role: .cancel) {}
        } message: { amount in
            Text(Money.format(amount))
        }
        .overlay(alignment: .bottom) { ToastView(text: $toast) }
    }

    /// Kumbaraya ekler; hedefi aşan kısım eklenmez (`FinanceStore.addSavingsContribution`).
    private func add(_ amount: Double, fromBudget: Bool) {
        let added = store.addSavingsContribution(amount, fromBudget: fromBudget)
        if added > 0 { toast = L("birikim_kumbarasina_eklendi", Money.format(added)) }
    }
}

/// Birikim geçmişi satırı: tutar, tarih-saat ve "Bütçeden" / "Bütçe dışı" etiketi (Android `SavingsHistoryRow`).
private struct SavingsHistoryRow: View {
    let contribution: SavingsContribution

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Money.format(contribution.amount))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(GFColor.green)
                    .lineLimit(1)
                Text(Self.dateText(contribution.timestampMillis))
                    .font(.system(size: 11))
                    .foregroundStyle(GFColor.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(contribution.fromBudget ? L("birikim_etiket_butce") : L("birikim_etiket_disari"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(GFColor.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// Android `formatLocalized("yMMMdjmm", …)`: uygulama dilinde tarih ve saat.
    private static func dateText(_ millis: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.setLocalizedDateFormatFromTemplate("yMMMdjmm")
        return formatter.string(from: Date(millis: millis))
    }
}

/// Eklenecek tutarı soran pencere (Android `SavingsAmountDialog`). Tutar ülkenin ayraçlarıyla okunur ve ana
/// birimin kuruşuna yuvarlanır; hedefin kalanını aşan kısmı `addSavingsContribution` eklemez.
private struct SavingsAmountEditor: View {
    let onConfirm: (Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        let parsed = Money.parseInput(text).map { Money.roundToCurrency($0, MoneyPreferences.main) }
        let valid = parsed.map { $0 > 0 } ?? false
        NavigationStack {
            Form {
                Section {
                    TextField(L("birikim_ekle_tutar", MoneyPreferences.main.symbol), text: $text.limited(to: 16))
                        .keyboardType(.decimalPad)
                } header: {
                    Text(L("birikim_ekle_tutar", MoneyPreferences.main.symbol))
                }
            }
            .navigationTitle(L("birikim_ekle_btn"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("vazgec")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("ekle")) {
                        if let parsed, parsed > 0 { onConfirm(parsed) }
                        dismiss()
                    }
                    .disabled(!valid)
                }
            }
        }
    }
}
