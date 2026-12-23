import SwiftUI
import UIKit

// İşlem düzenleyicisinin kart tabanlı parçaları (Android `TransactionEditorSheet`, `EditorToggleChip`,
// `AccountPickerField`, `ScannedReceiptPhoto`). Compose'un çerçeveli alan bileşeninin iOS'ta karşılığı
// olmadığından çerçeve ve etiket elle çizilir.

/// Alanın üstündeki küçük bölüm başlığı ("Kategori", "Tarih", "Ödeme Yöntemi").
struct EditorSectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(GFColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Android `OutlinedTextField` görünümü: yüzey renkli, çerçeveli kutu; etiket üstte küçük yazılır,
/// odaktayken çerçeve ve etiket [focusColor] olur.
struct EditorFieldBox<Content: View>: View {
    let label: String
    var isFocused = false
    var focusColor: Color = GFColor.accent
    var minHeight: CGFloat = 56
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(isFocused ? focusColor : GFColor.textSecondary)
                .lineLimit(1)
                .accessibilityHidden(true)
            content
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isFocused ? focusColor : GFColor.divider, lineWidth: isFocused ? 2 : 1)
        )
    }
}

/// Tutar alanının yanındaki seçim kutucukları ("AI Fişli", tekrar simgesi). Uzun basma isteğe bağlıdır
/// (tekrar kutucuğunda "Tekrarlama ayarları" penceresini açar). Kapalı kutucuk soluk görünür.
struct EditorToggleChip: View {
    let label: String
    let symbol: String
    let selected: Bool
    let accent: Color
    var iconOnly = false
    var enabled = true
    var height: CGFloat = 64
    let onTap: () -> Void
    var onLongPress: (() -> Void)?

    var body: some View {
        let active = selected && enabled
        let idle = GFColor.textSecondary.opacity(enabled ? 1 : 0.45)
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(active ? accent : idle)
            if !iconOnly {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(active ? GFColor.textPrimary : idle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, 8)
        .frame(width: 80, height: height)
        .background(active ? accent.opacity(0.22) : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(active ? accent : GFColor.divider))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture {
            guard enabled else { return }
            onTap()
        }
        .onLongPressGesture {
            guard enabled, let onLongPress else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onLongPress()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            guard enabled else { return }
            onTap()
        }
        .disabled(!enabled)
    }
}

/// Ödeme yöntemi: üç eşit kutucuk (Android'deki seçim kutusu). [stacked] simgeyi yazının üstüne koyar
/// (tekrarlama ayarları penceresindeki görünüm).
struct PaymentMethodSelector: View {
    @Binding var selection: PaymentMethod
    var stacked = false

    var body: some View {
        HStack(spacing: 8) {
            ForEach(PaymentMethod.allCases, id: \.self) { method in
                let selected = selection == method
                Button {
                    selection = method
                } label: {
                    tileContent(method, selected: selected)
                        .frame(maxWidth: .infinity)
                        .frame(height: stacked ? 54 : 38)
                        .padding(.horizontal, 4)
                        .background(selected ? GFColor.cardActive : GFColor.surface,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(selected ? GFColor.accent : GFColor.divider))
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(method.label)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private func tileContent(_ method: PaymentMethod, selected: Bool) -> some View {
        let iconColor = selected ? GFColor.accent : GFColor.textSecondary
        let textColor = selected ? GFColor.textPrimary : GFColor.textSecondary
        if stacked {
            VStack(spacing: 4) {
                Image(systemName: method.symbol).font(.system(size: 16)).foregroundStyle(iconColor)
                Text(method.label)
                    .font(.system(size: 10, weight: selected ? .bold : .regular))
                    .foregroundStyle(textColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        } else {
            HStack(spacing: 5) {
                Image(systemName: method.symbol).font(.system(size: 14)).foregroundStyle(iconColor)
                Text(method.label)
                    .font(.system(size: 11, weight: selected ? .bold : .regular))
                    .foregroundStyle(textColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }
}

/// Hesap seçici (Android `AccountPickerField`): başlık, hesap türü simgesi, "Ad · KOD" ve açılır liste.
struct EditorAccountPicker: View {
    let accounts: [AccountRecord]
    let selectedId: String
    let onSelect: (String) -> Void

    var body: some View {
        let selected = accounts.first { $0.id == selectedId }
        VStack(spacing: 6) {
            EditorSectionLabel(text: L("acc_field"))
            Menu {
                ForEach(accounts, id: \.id) { account in
                    Button {
                        onSelect(account.id)
                    } label: {
                        Label(Self.title(account), systemImage: account.id == selectedId ? "checkmark" : account.accountType.symbol)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if let selected {
                        Image(systemName: selected.accountType.symbol)
                            .font(.system(size: 15))
                            .foregroundStyle(selected.accountType.color)
                    }
                    Text(selected.map(Self.title) ?? "—")
                        .font(.system(size: 14))
                        .foregroundStyle(GFColor.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(GFColor.textSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected.map { $0.accountType.color.opacity(0.6) } ?? GFColor.divider))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .accessibilityLabel(L("acc_field"))
            .accessibilityValue(selected.map(Self.title) ?? "")
        }
    }

    private static func title(_ account: AccountRecord) -> String {
        "\(account.displayName) · \(account.currencyCode)"
    }
}

/// Fiş fotoğrafı (Android `ScannedReceiptPhoto`): 120 pt siyah kutu, sol üstte "tam ekran" etiketi; dokununca tam ekran.
struct EditorReceiptPhoto: View {
    let image: UIImage
    let onTap: () -> Void

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity)
            .frame(height: 120)
            .background(Color.black)
            .overlay(alignment: .topLeading) {
                Text(L("fis_fotografi_tam_ekran"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
                    .padding(8)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(L("fis_fotografi_tam_ekran_2"))
    }
}
