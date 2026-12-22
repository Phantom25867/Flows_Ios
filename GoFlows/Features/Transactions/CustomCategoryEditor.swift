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

/// Özel kategori ekleme ve düzenleme.
/// - Yeni kategori: Android'deki 4 adımlı sihirbaz (`CategoryWizard`): 1/4 ad → 2/4 simge (aramalı; simgeye dokununca
///   ilerler) → 3/4 alt kategori adı ("Atla / Sadece Kategori" ile yalnızca kategori) → 4/4 alt kategori simgesi →
///   "Tamamla & Kaydet".
/// - Düzenleme: ad ve simge tek sayfada.
struct CustomCategoryEditor: View {
    let store: FinanceStore
    let request: CustomCategorySheet
    /// Yeni kategori oluşturulunca (kategori kimliği, alt kategori kimliği) bildirilir.
    let onCreated: (String?, String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var icon: String
    @State private var iconQuery = ""
    @State private var wizard = CategoryWizard()
    @FocusState private var nameFocused: Bool

    init(store: FinanceStore, request: CustomCategorySheet, onCreated: @escaping (String?, String?) -> Void) {
        self.store = store
        self.request = request
        self.onCreated = onCreated
        switch request {
        case .newCategory:
            _name = State(initialValue: "")
            _icon = State(initialValue: CategoryWizard.defaultIcon)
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

    private var isSub: Bool {
        if case .renameSubCategory = request { return true }
        return false
    }

    var body: some View {
        switch request {
        case .newCategory(let type):
            wizardBody(type: type)
        case .renameCategory, .renameSubCategory:
            renameBody
        }
    }

    // MARK: Sihirbaz

    private func wizardBody(type: TransactionType) -> some View {
        let step = wizard.step
        return NavigationStack {
            VStack(spacing: 14) {
                switch step {
                case .name:
                    nameField(label: L("kategori_adi"), text: $wizard.name)
                    Spacer(minLength: 0)
                case .icon:
                    iconStep(selection: wizard.icon)
                case .subName:
                    nameField(label: L("alt_kategori_adi"), text: $wizard.subName)
                    Spacer(minLength: 0)
                case .subIcon:
                    iconStep(selection: wizard.subIcon)
                }
                wizardButtons(type: type)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(GFColor.card.ignoresSafeArea())
            .navigationTitle(Self.title(for: step))
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents(step == .name || step == .subName ? [.medium, .large] : [.large])
        .presentationDragIndicator(.visible)
        .onChange(of: step) { _, newStep in
            // Android'deki gibi her simge adımı boş aramayla başlar; ad adımlarında klavye açılır.
            iconQuery = ""
            nameFocused = newStep == .name || newStep == .subName
        }
        .onAppear { nameFocused = true }
    }

    private static func title(for step: CategoryWizard.Step) -> String {
        switch step {
        case .name: return L("n_1_4_kategori_adini")
        case .icon: return L("n_2_4_kategori_simgesini")
        case .subName: return L("n_3_4_alt_kategori")
        case .subIcon: return L("n_4_4_alt_kategori")
        }
    }

    private func nameField(label: String, text: Binding<String>) -> some View {
        EditorFieldBox(label: label, isFocused: nameFocused) {
            TextField("", text: text)
                .font(.system(size: 16))
                .foregroundStyle(GFColor.textPrimary)
                .focused($nameFocused)
                .submitLabel(.next)
                .onSubmit { wizard.next() }
                .accessibilityLabel(label)
        }
    }

    private func iconStep(selection: String) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(GFColor.textSecondary)
                TextField(L("simge_ara"), text: $iconQuery)
                    .font(.system(size: 14))
                    .foregroundStyle(GFColor.textPrimary)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !iconQuery.isEmpty {
                    Button { iconQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(GFColor.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("temizle"))
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(GFColor.divider))

            ScrollView {
                IconPicker(selection: Binding(get: { selection }, set: { wizard.pick(icon: $0) }),
                           query: iconQuery, columns: 4, cellSize: 56)
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// Android'deki pencere düğmeleri: ana düğme (İleri / Tamamla & Kaydet), altında Vazgeç ya da Geri;
    /// 3/4'te ayrıca "Atla / Sadece Kategori".
    private func wizardButtons(type: TransactionType) -> some View {
        let step = wizard.step
        let primaryTitle: String
        switch step {
        case .name: primaryTitle = L("ileri_simge_sec")
        case .icon: primaryTitle = L("ileri_alt_kategoriye_gec")
        case .subName: primaryTitle = L("ileri_alt_kategori_simgesi")
        case .subIcon: primaryTitle = L("tamamla_kaydet")
        }
        let enabled = wizard.canAdvance
        return VStack(spacing: 6) {
            Button {
                if step == .subIcon { finish(type: type, skipSubCategory: false) } else { wizard.next() }
            } label: {
                Text(primaryTitle)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(enabled ? GFColor.onAccent : GFColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(enabled ? GFColor.accent : GFColor.cardActive,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!enabled)

            HStack {
                Button(step == .name ? L("vazgec") : L("geri")) {
                    if !wizard.back() { dismiss() }
                }
                .foregroundStyle(GFColor.textSecondary)
                Spacer()
                if step == .subName {
                    Button(L("atla_sadece_kategori")) { finish(type: type, skipSubCategory: true) }
                        .foregroundStyle(GFColor.orange)
                }
            }
            .font(.system(size: 15, weight: .semibold))
            .buttonStyle(.plain)
            .frame(minHeight: 40)
        }
    }

    private func finish(type: TransactionType, skipSubCategory: Bool) {
        guard let result = wizard.result(skipSubCategory: skipSubCategory) else { return }
        let categoryId = store.createCustomCategory(type: type, name: result.name, iconName: result.icon)
        var subId: String?
        if let subName = result.subName {
            subId = store.createCustomSubCategory(parentId: categoryId, name: subName,
                                                  iconName: result.subIcon ?? CategoryWizard.defaultIcon)
        }
        onCreated(categoryId, subId)
        dismiss()
    }

    // MARK: Düzenleme

    private var renameBody: some View {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return NavigationStack {
            Form {
                Section(isSub ? L("alt_kategori_adi") : L("kategori_adi")) {
                    TextField(isSub ? L("alt_kategori_adi") : L("kategori_adi"), text: $name)
                }
                Section(L("ios_icon")) {
                    IconPicker(selection: $icon, query: iconQuery)
                }
            }
            .searchable(text: $iconQuery, prompt: L("simge_ara"))
            .navigationTitle(L("duzenle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("vazgec")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("kaydet")) { rename(trimmed) }
                        .disabled(trimmed.isEmpty)
                }
            }
        }
    }

    private func rename(_ trimmed: String) {
        switch request {
        case .newCategory:
            break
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
    var columns = 6
    var cellSize: CGFloat = 42

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let options = MaterialSymbol.options.filter { q.isEmpty || $0.replacingOccurrences(of: "_", with: " ").contains(q) }
        let corner: CGFloat = cellSize > 50 ? 12 : 10
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button { selection = option } label: {
                    Image(systemName: MaterialSymbol.sf(option))
                        .font(.system(size: cellSize * 0.43))
                        .foregroundStyle(selected ? GFColor.accent : GFColor.textPrimary)
                        .frame(width: cellSize, height: cellSize)
                        .background(selected ? GFColor.accent.opacity(0.25) : GFColor.surface,
                                    in: RoundedRectangle(cornerRadius: corner))
                        .overlay(RoundedRectangle(cornerRadius: corner).stroke(selected ? GFColor.accent : GFColor.divider))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.replacingOccurrences(of: "_", with: " "))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}
