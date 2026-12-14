import SwiftUI

/// Ana ekran: alt sekmeler, üst çubuk ve ortadaki ekle düğmesi (Android `GoFlowsMainScreen`).
struct MainView: View {
    let store: FinanceStore
    let onLogout: () -> Void

    enum Tab: Hashable { case overview, transactions }

    @State private var selectedTab: Tab = .overview
    @State private var editor: EditorRequest?
    @State private var showSettings = false

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                DashboardView(store: store, onSeeAll: { selectedTab = .transactions }, onEdit: { editor = .edit($0) })
                    .toolbar { topBar(title: L("genel_bakis")) }
            }
            .tabItem { Label(L("genel_bakis"), systemImage: "house.fill") }
            .tag(Tab.overview)

            NavigationStack {
                TransactionsView(store: store, onEdit: { editor = .edit($0) })
                    .toolbar { topBar(title: L("islemler")) }
            }
            .tabItem { Label(L("islemler"), systemImage: "list.bullet.rectangle.portrait.fill") }
            .tag(Tab.transactions)
        }
        .overlay(alignment: .bottomTrailing) { addButton }
        .sheet(item: $editor) { request in
            TransactionEditorView(store: store, request: request)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(store: store, onLogout: onLogout)
        }
    }

    @ToolbarContentBuilder
    private func topBar(title: String) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            HStack(spacing: 10) {
                AppLogo(size: 30)
                Text(title).font(.title3.bold()).foregroundStyle(.white)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill").foregroundStyle(GFColor.textMuted)
            }
            .accessibilityLabel(L("ayarlar"))
        }
    }

    /// Gider ve gelir ekleme düğmesi: dokununca gider, menüden gelir.
    private var addButton: some View {
        Menu {
            Button {
                editor = .new(.INCOME)
            } label: {
                Label(L("gelir_3"), systemImage: "arrow.down.circle")
            }
            Button {
                editor = .new(.EXPENSE)
            } label: {
                Label(L("gider_2"), systemImage: "arrow.up.circle")
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 58, height: 58)
                .background(GFColor.green, in: Circle())
                .shadow(color: GFColor.green.opacity(0.4), radius: 10, y: 4)
        } primaryAction: {
            editor = .new(.EXPENSE)
        }
        .accessibilityLabel(L("yeni_islem_ekle"))
        .padding(.trailing, 20)
        .padding(.bottom, 64)
    }
}

/// İşlem düzenleyicinin açılma isteği.
enum EditorRequest: Identifiable {
    case new(TransactionType)
    case edit(TransactionItem)

    var id: String {
        switch self {
        case .new(let type): return "new_\(type.rawValue)"
        case .edit(let item): return item.id
        }
    }
}
