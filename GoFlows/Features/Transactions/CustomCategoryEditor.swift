import SwiftUI

/// Özel kategori sayfasının açılma isteği.
enum CustomCategorySheet: Identifiable {
    case newCategory(TransactionType)
    case renameCategory(String)
    case renameSubCategory(String)

    var id: String {
        switch self {
        case .newCategory(let type): return "new_\(type.rawValue)"
        case .renameCategory(let id): return "cat_\(id)"
        case .renameSubCategory(let id): return "sub_\(id)"
        }
    }
}

/// Özel kategori ekleme ve düzenleme (Android'deki 4 adımlı kategori oluşturma penceresinin tek sayfalık karşılığı):
/// ad, simge ve isteğe bağlı ilk alt kategori. Düzenlemede yalnızca ad ve simge değişir.
struct CustomCategoryEditor: View {
    let store: FinanceStore
    let request: CustomCategorySheet
    /// Yeni kategori oluşturulunca (kategori kimliği, alt kategori kimliği) bildirilir.
    let onCreated: (String?, String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var icon: String
    @State private var subName = ""
    @State private var subIcon = "more_horiz"
    @State private var iconQuery = ""

    init(store: FinanceStore, request: CustomCategorySheet, onCreated: @escaping (String?, String?) -> Void) {
        self.store = store
        self.request = request
        self.onCreated = onCreated
        switch request {
        case .newCategory:
            _name = State(initialValue: "")
            _icon = State(initialValue: "shopping_bag")
        case .renameCategory(let id):
            let record = store.customCategory(id)
            _name = State(initialValue: record?.nameKey ?? "")
            _icon = State(initialValue: record?.iconName ?? "more_horiz")
        case .renameSubCategory(let id):
            let record = store.subCategoriesByParent.values.joined().first { $0.id == id }
            _name = State(initialValue: record?.nameKey ?? "")
            _icon = State(initialValue: record?.iconName ?? "more_horiz")
        }
    }

    private var isNew: Bool {
        if case .newCategory = request { return true }
        return false
    }

    private var isSub: Bool {
        if case .renameSubCategory = request { return true }
        return false
    }

    var body: some View {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        NavigationStack {
            Form {
                Section(isSub ? L("alt_kategori_adi") : L("kategori_adi")) {
                    TextField(isSub ? L("alt_kategori_adi") : L("kategori_adi"), text: $name)
                }
                Section(L("ios_icon")) {
                    IconPicker(selection: $icon, query: iconQuery)
                }
                if isNew {
                    Section(L("ios_subcategory_optional")) {
                        TextField(L("alt_kategori_adi"), text: $subName)
                        if !subName.trimmingCharacters(in: .whitespaces).isEmpty {
                            IconPicker(selection: $subIcon, query: iconQuery)
                        }
                    }
                }
            }
            .searchable(text: $iconQuery, prompt: L("simge_ara"))
            .navigationTitle(isNew ? L("kategori_ekle") : L("duzenle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("vazgec")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? L("tamamla_kaydet") : L("kaydet")) { save(trimmed) }
                        .disabled(trimmed.isEmpty)
                }
            }
        }
    }

    private func save(_ trimmed: String) {
        switch request {
        case .newCategory(let type):
            let categoryId = store.createCustomCategory(type: type, name: trimmed, iconName: icon)
            let sub = subName.trimmingCharacters(in: .whitespaces)
            let subId = sub.isEmpty ? nil : store.createCustomSubCategory(parentId: categoryId, name: sub, iconName: subIcon)
            onCreated(categoryId, subId)
        case .renameCategory(let id):
            store.renameCustomCategory(id, name: trimmed, iconName: icon)
        case .renameSubCategory(let id):
            store.renameCustomSubCategory(id, name: trimmed, iconName: icon)
        }
        dismiss()
    }
}

/// Simge ızgarası; arama Material adına göre süzer.
private struct IconPicker: View {
    @Binding var selection: String
    let query: String

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let options = MaterialSymbol.options.filter { q.isEmpty || $0.replacingOccurrences(of: "_", with: " ").contains(q) }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button { selection = option } label: {
                    Image(systemName: MaterialSymbol.sf(option))
                        .font(.system(size: 18))
                        .foregroundStyle(selected ? GFColor.accent : GFColor.textPrimary)
                        .frame(width: 42, height: 42)
                        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? GFColor.accent : GFColor.divider))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}
