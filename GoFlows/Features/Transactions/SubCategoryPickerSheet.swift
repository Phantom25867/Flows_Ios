import SwiftUI

/// Alt kategori seçimi isteği: alt kategorisi olan kategoriye dokununca açılır.
struct SubCategoryPickRequest: Identifiable {
    let categoryId: String
    var id: String { categoryId }
}

/// "Alt kategori seç" sayfası (Android `TransactionEditorSheet` alt kategori penceresi): üstte kategori simgesi,
/// adı ve "Alt kategori seç"; altında 3 sütunlu ızgara, seçili olanda tik. Dokununca seçip kapanır.
/// Kendi alt kategorilerinde basılı tutunca düzenle / sil.
struct SubCategoryPickerSheet: View {
    let store: FinanceStore
    let type: TransactionType
    let categoryId: String
    let selectedId: String?
    let onSelect: (String) -> Void
    /// Silinen alt kategori seçiliyse düzenleyici seçimi boşaltır.
    let onDeleted: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var editing: CustomCategorySheet?
    @State private var pendingDeletion: String?

    private struct Header {
        let name: String
        let symbol: String
        let color: Color
    }

    private var header: Header {
        if let custom = store.customCategory(categoryId) {
            return Header(name: custom.nameKey, symbol: MaterialSymbol.sf(custom.iconName), color: Color(hex: custom.colorHex))
        }
        let builtIn = TransactionCategory.fromId(categoryId) ?? .fallback(for: type)
        return Header(name: builtIn.label, symbol: builtIn.symbol, color: builtIn.color)
    }

    /// Çok kullanılan önce, "Diğer" her zaman en sonda (Android `dialogSubCategories`).
    private var subCategories: [SubCategoryRecord] {
        let subs = store.subCategoriesByParent[categoryId] ?? []
        var usage: [String: Int] = [:]
        for item in store.transactions where item.type == type {
            if let id = item.subCategoryId { usage[id, default: 0] += 1 }
        }
        return subs.sorted { a, b in
            let aOther = a.id.hasSuffix("_other"), bOther = b.id.hasSuffix("_other")
            if aOther != bOther { return bOther }
            let aUse = usage[a.id] ?? 0, bUse = usage[b.id] ?? 0
            return aUse != bUse ? aUse > bUse : a.sortOrder < b.sortOrder
        }
    }

    var body: some View {
        let info = header
        let subs = subCategories
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: info.symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(info.color)
                    .frame(width: 44, height: 44)
                    .background(info.color.opacity(0.18), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.name)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(GFColor.textPrimary)
                        .lineLimit(1)
                    Text(L("alt_kategori_sec"))
                        .font(.system(size: 13))
                        .foregroundStyle(GFColor.textSecondary)
                    if subs.contains(where: \.isCustom) {
                        Text(L("ozel_kategori_basili_tut"))
                            .font(.system(size: 11))
                            .foregroundStyle(GFColor.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(GFColor.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("kapat"))
            }
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .padding(.top, 18)

            Rectangle()
                .fill(GFColor.divider)
                .frame(height: 1)
                .padding(.horizontal, 20)

            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(subs, id: \.id) { sub in
                        tile(sub, accent: info.color)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(GFColor.card)
        .sheet(item: $editing) { request in
            CustomCategoryEditor(store: store, request: request) { _, _ in }
        }
        .alert(L("sil"), isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })) {
            Button(L("sil"), role: .destructive) {
                if let id = pendingDeletion {
                    store.deleteCustomSubCategory(id)
                    onDeleted(id)
                }
                pendingDeletion = nil
            }
            Button(L("vazgec"), role: .cancel) { pendingDeletion = nil }
        } message: {
            Text(L("ozel_alt_kategori_silme_notu"))
        }
    }

    private func tile(_ sub: SubCategoryRecord, accent: Color) -> some View {
        let isSelected = sub.id == selectedId
        let name = sub.isCustom ? sub.nameKey : L(sub.nameKey)
        return Button {
            onSelect(sub.id)
            dismiss()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isSelected ? "checkmark" : MaterialSymbol.sf(sub.iconName))
                    .font(.system(size: 14, weight: isSelected ? .bold : .regular))
                    .foregroundStyle(isSelected ? accent : GFColor.subCategoryAccent(sub.sortOrder))
                    .frame(width: 18)
                Text(name)
                    .font(.system(size: 11, weight: isSelected ? .bold : .regular))
                    .foregroundStyle(GFColor.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isSelected ? accent.opacity(0.22) : GFColor.surface,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(isSelected ? accent : GFColor.divider))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            if sub.isCustom {
                Button { editing = .renameSubCategory(sub.id) } label: { Label(L("duzenle"), systemImage: "pencil") }
                Button(role: .destructive) { pendingDeletion = sub.id } label: { Label(L("sil"), systemImage: "trash") }
            }
        }
    }
}
