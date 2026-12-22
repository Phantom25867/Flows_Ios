import SwiftUI

// Ayarlar ekranının kart ve satır yapı taşları (Android `SettingsScreen.kt`: `SettingsCard`, `SettingsNavRow`,
// `SettingsExpandableRow`, `SettingsSubPanel`, `SettingsSubRow`, `SettingsSubSwitchRow`, `SettingsInfoRow`).
// Ölçüler Android'den: kart 16 köşe; ana satır 36'lık simge kutusu, 14 pt başlık; alt panel satırı 18'lik simge, 13 pt başlık.

/// Ayarlar kartı (Android `SettingsCard`): kart zemini, ince çerçeve; içindeki satırlar alt alta dizilir.
struct SettingsCardBox<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GFColor.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(GFColor.divider))
    }
}

/// Ana satırın solundaki yuvarlatılmış simge kutusu (Android `SettingsRowIcon`).
struct SettingsRowIcon: View {
    let symbol: String
    var tint: Color = GFColor.accent

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Karttaki ana satır (Android `SettingsNavRow`): simge kutusu, başlık, açıklama, sağda değer ve ok.
/// Kırmızı başlıklı (tehlikeli) satırda simge de aynı renktedir. Kilitli satır soluk ve dokunulmazdır.
struct SettingsNavRow: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    var titleColor: Color? = nil
    var trailingSymbol: String = "chevron.right"
    var locked: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SettingsRowIcon(symbol: symbol, tint: titleColor ?? GFColor.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(titleColor ?? GFColor.textPrimary)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(GFColor.textSecondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                if let value {
                    // Değer başlığa yer bırakacak kadar sınırlıdır (başlık kesilmesin).
                    Text(value)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(GFColor.accent)
                        .lineLimit(1)
                        .frame(maxWidth: 110, alignment: .trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if locked {
                    SettingsGuestLockHint()
                } else {
                    Image(systemName: trailingSymbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(GFColor.textSecondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(locked)
        .opacity(locked ? 0.5 : 1)
    }
}

/// Açılır kart (Android `SettingsExpandableRow`): ana satır + altında girintili alt panel. Kapalıyken sağda özet görünür.
struct SettingsExpandableRow<Content: View>: View {
    let symbol: String
    let title: String
    let subtitle: String
    var summary: String? = nil
    @Binding var isExpanded: Bool
    var titleColor: Color? = nil
    var locked: Bool = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsNavRow(symbol: symbol, title: title, subtitle: subtitle,
                           value: isExpanded ? nil : summary, titleColor: titleColor,
                           trailingSymbol: isExpanded ? "chevron.up" : "chevron.down", locked: locked) {
                withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
            }
            .accessibilityValue(isExpanded ? L("acik") : L("kapali"))
            if isExpanded && !locked {
                SettingsSubPanel { content }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

/// Açılır satırın alt seçenekleri için girintili, sol kenarı vurgulu panel (Android `SettingsSubPanel`).
struct SettingsSubPanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GFColor.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.leading, 12)
            // Soldaki vurgu çizgisi panelin boyu kadardır (Android: 2 dp, %50 vurgu rengi, 10 dp boşluk).
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(GFColor.accent.opacity(0.5))
                    .frame(width: 2)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 32)
            .padding(.trailing, 12)
            .padding(.bottom, 12)
    }
}

/// Alt panel satırı (Android `SettingsSubRow`): ana satırdan küçük ve sade.
struct SettingsSubRow: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    var titleColor: Color? = nil
    var locked: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(titleColor ?? GFColor.accent)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(titleColor ?? GFColor.textPrimary)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(GFColor.textSecondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                if let value {
                    Text(value)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(GFColor.accent)
                        .lineLimit(1)
                        .frame(maxWidth: 96, alignment: .trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if locked {
                    SettingsGuestLockHint()
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(GFColor.textSecondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(locked)
        .opacity(locked ? 0.5 : 1)
    }
}

/// Alt panelde anahtarlı satır (Android `SettingsSubSwitchRow`).
struct SettingsSubSwitchRow: View {
    let symbol: String
    let title: String
    let subtitle: String
    /// Açıklamanın rengi (ör. izin gerektiğinde turuncu); verilmezse ikincil renk.
    var subtitleColor: Color? = nil
    @Binding var isOn: Bool
    var locked: Bool = false

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(GFColor.accent)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(GFColor.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(subtitleColor ?? GFColor.textSecondary)
                        .lineLimit(3)
                    if locked { SettingsGuestLockHint() }
                }
            }
        }
        .toggleStyle(.switch)
        .tint(GFColor.accent)
        .disabled(locked)
        .opacity(locked ? 0.5 : 1)
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
    }
}

/// Alt panel satırları arasındaki çizgi (Android `SettingsSubDivider`).
struct SettingsSubDivider: View {
    var body: some View {
        Rectangle().fill(GFColor.divider).frame(height: 1).padding(.horizontal, 12)
    }
}

/// Kart içindeki ana satırlar arasındaki çizgi (Android `SettingsDivider`).
struct SettingsDivider: View {
    var body: some View {
        Rectangle().fill(GFColor.divider).frame(height: 1).padding(.horizontal, 16)
    }
}

/// Yalnızca bilgi gösteren satır (Android `SettingsInfoRow`): simge kutusu, başlık, sağda değer.
struct SettingsInfoRow: View {
    let symbol: String
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            SettingsRowIcon(symbol: symbol)
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(GFColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(GFColor.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }
}

/// Açılır panel içindeki küçük alan başlığı (Android `SettingsFieldLabel`).
struct SettingsFieldLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(GFColor.textSecondary)
            .padding(.leading, 2)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Misafir modunda kapalı satırın yanında saydam kilit simgesi ve kısa açıklama (Android `GuestLockHint`).
struct SettingsGuestLockHint: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(GFColor.textSecondary.opacity(0.6))
            Text(L("misafir_modunda_kapali")).font(.system(size: 10)).foregroundStyle(GFColor.textSecondary).lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }
}
