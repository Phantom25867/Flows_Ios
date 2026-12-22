import SwiftUI

extension View {
    /// `FinanceStore.notice` bilgisini altta gösterir (Android snackbar'ı); silmede "Geri Al" düğmesi vardır.
    /// Bilgi 4 sn görünür; süre dolunca silme kesinleşir. Üst üste açılan sayfalarda her ekran kendisi gösterir.
    func noticeBar(store: FinanceStore, bottomPadding: CGFloat) -> some View {
        modifier(NoticeBar(store: store, bottomPadding: bottomPadding))
    }
}

private struct NoticeBar: ViewModifier {
    let store: FinanceStore
    let bottomPadding: CGFloat

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let notice = store.notice { bar(notice) }
            }
            .task(id: store.notice?.id) {
                guard let shown = store.notice?.id else { return }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, store.notice?.id == shown else { return }
                withAnimation { store.dismissNotice() }
            }
    }

    private func bar(_ notice: AppNotice) -> some View {
        HStack(spacing: 12) {
            Text(notice.text)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(GFColor.textPrimary)
                .lineLimit(2)
            if notice.canUndo {
                Spacer(minLength: 8)
                Button(L("geri_al")) { withAnimation { store.undoDelete() } }
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(GFColor.accent)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: notice.canUndo ? .infinity : nil)
        .background(GFColor.cardActive, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
        .padding(.horizontal, 16)
        .padding(.bottom, bottomPadding)
        .transition(.opacity)
    }
}
