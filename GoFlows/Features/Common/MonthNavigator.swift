import SwiftUI

/// Bütçe dönemi gezgini: önceki/sonraki dönem, başlık, dönem aralığı ve "Bugün" (Android `MonthNavigatorBar`).
struct MonthNavigator: View {
    @Binding var period: YearMonth

    var body: some View {
        let isCurrent = period == BudgetPeriod.current
        HStack {
            Button {
                period = period.shifted(by: -1)
            } label: {
                Image(systemName: "chevron.left").frame(width: 36, height: 36)
            }
            .accessibilityLabel(L("onceki_ay"))
            Spacer()
            VStack(spacing: 2) {
                Text(BudgetPeriod.title(period)).font(.headline).foregroundStyle(GFColor.textPrimary)
                if let range = BudgetPeriod.rangeText(period) {
                    Text(range).font(.caption2).foregroundStyle(GFColor.textSecondary)
                }
            }
            if !isCurrent {
                Button(L("bugun")) { period = BudgetPeriod.current }
                    .font(.caption.bold())
                    .foregroundStyle(GFColor.accent)
                    .padding(.leading, 6)
            }
            Spacer()
            Button {
                period = period.shifted(by: 1)
            } label: {
                Image(systemName: "chevron.right").frame(width: 36, height: 36)
            }
            .accessibilityLabel(L("sonraki_ay"))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(GFColor.textMuted)
    }
}

/// Renkli nokta + etiket (grafik açıklamaları).
struct LegendDot: View {
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.caption2).foregroundStyle(GFColor.textSecondary).lineLimit(1)
        }
    }
}

/// Yuvarlak uçlu ilerleme çubuğu.
struct ProgressBar: View {
    let value: Double
    let color: Color
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(GFColor.surface)
                Capsule().fill(color).frame(width: geo.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.35), value: value)
    }
}
