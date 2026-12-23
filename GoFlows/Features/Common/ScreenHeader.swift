import SwiftUI

/// Tam ekran sayfaların üst satırı (Android `DashboardDetailFrame`, Ayarlar/Hesaplar/Aile/Birikim başlıkları):
/// solda geri oku, kalın başlık, isteğe bağlı alt başlık ve sağda isteğe bağlı düğme(ler).
struct GFScreenHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let onBack: () -> Void
    let trailing: Trailing

    init(
        title: String,
        subtitle: String? = nil,
        onBack: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.onBack = onBack
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onBack) {
                Image(systemName: "arrow.left")
                    .font(.system(size: 20, weight: .medium))
                    .flipsForRightToLeftLayoutDirection(true)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(GFColor.textPrimary)
            .accessibilityLabel(L("geri"))

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(GFColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(GFColor.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            trailing
                .foregroundStyle(GFColor.accent)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
    }
}

extension GFScreenHeader where Trailing == EmptyView {
    /// Sağ düğmesi olmayan başlık.
    init(title: String, subtitle: String? = nil, onBack: @escaping () -> Void) {
        self.init(title: title, subtitle: subtitle, onBack: onBack) { EmptyView() }
    }
}

/// Tek amaçlı tam ekran sayfanın çerçevesi (Android `DashboardDetailFrame`): uygulama zemini, üstte
/// `GFScreenHeader`, altında içerik. Sayfa `fullScreenCover` ile açılmak üzere tasarlandı; `onBack` sayfayı kapatır.
struct GFDetailFrame<Trailing: View, Content: View>: View {
    let title: String
    let subtitle: String?
    let onBack: () -> Void
    let trailing: Trailing
    let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        onBack: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.onBack = onBack
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            GFScreenHeader(title: title, subtitle: subtitle, onBack: onBack) { trailing }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background { GFColor.background.ignoresSafeArea() }
    }
}

extension GFDetailFrame where Trailing == EmptyView {
    /// Sağ düğmesi olmayan çerçeve.
    init(
        title: String,
        subtitle: String? = nil,
        onBack: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title: title, subtitle: subtitle, onBack: onBack, trailing: { EmptyView() }, content: content)
    }
}
