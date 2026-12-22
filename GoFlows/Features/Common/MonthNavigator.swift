import SwiftUI

/// Bütçe dönemi gezgini: önceki/sonraki dönem, başlık, dönem aralığı ve "Bugün" (Android `MonthNavigatorBar`).
struct MonthNavigator: View {
    @Binding var period: YearMonth

    var body: some View {
        let isCurrent = period == BudgetPeriod.current
        HStack(spacing: 0) {
            Button {
                period = period.shifted(by: -1)
            } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel(L("onceki_ay"))
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                Image(systemName: "calendar").font(.system(size: 16)).foregroundStyle(GFColor.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(BudgetPeriod.title(period)).font(.system(size: 15, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                    // Bütçe dönemi ayın 1'inde başlamıyorsa gerçek tarih aralığı gösterilir.
                    if let range = BudgetPeriod.rangeText(period) {
                        Text(range).font(.system(size: 11)).foregroundStyle(GFColor.textSecondary)
                    }
                }
            }
            Spacer(minLength: 4)
            if !isCurrent {
                Button(L("bugun")) { period = BudgetPeriod.current }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(GFColor.accent)
                    .padding(.horizontal, 8)
            }
            Button {
                period = period.shifted(by: 1)
            } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .accessibilityLabel(L("sonraki_ay"))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(GFColor.textPrimary)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(GFColor.divider))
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
