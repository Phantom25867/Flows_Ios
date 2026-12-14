import SwiftUI

/// Ana ekran: alt sekmeler, üst çubuk ve ortadaki ekle düğmesi (Android `GoFlowsMainScreen`).
struct MainView: View {
    let store: FinanceStore
    let onLogout: () -> Void

    enum Tab: Hashable { case overview, transactions, budget, reports }

    @State private var selectedTab: Tab = .overview
    @State private var editor: EditorRequest?
    @State private var showSettings = false
    @State private var showAccounts = false
    @State private var showInvestments = false

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                DashboardView(store: store, onSeeAll: { selectedTab = .transactions }, onEdit: { editor = .edit($0) },
                              onOpenCard: openCard)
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

            NavigationStack {
                BudgetView(store: store, onQuickAdd: { editor = .newExpense($0) })
                    .toolbar { topBar(title: L("butce")) }
            }
            .tabItem { Label(L("butce"), systemImage: "wallet.pass.fill") }
            .tag(Tab.budget)

            NavigationStack {
                ReportsView(store: store)
                    .toolbar { topBar(title: L("raporlar")) }
            }
            .tabItem { Label(L("raporlar"), systemImage: "chart.bar.xaxis") }
            .tag(Tab.reports)
        }
        .overlay(alignment: .bottomTrailing) { addButton }
        // Portföy kartı güncel kalsın diye fiyatlar açılışta (15 dk'dan eskiyse) yenilenir.
        .task(id: store.assets.map(\.id)) { await store.refreshPrices() }
        // Bildirimler: işlemler, limitler veya bildirim ayarları değişince yeniden kurulur.
        .task(id: notificationInputs) {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            await NotificationScheduler.update(store: store)
        }
        .sheet(item: $editor) { request in
            switch request {
            case .newTransfer:
                TransferEditorView(store: store, existing: nil)
            case .edit(let item) where item.type == .TRANSFER:
                TransferEditorView(store: store, existing: item)
            default:
                TransactionEditorView(store: store, request: request)
            }
        }
        .sheet(isPresented: $showInvestments) {
            InvestmentsView(store: store)
        }
        .sheet(isPresented: $showAccounts) {
            AccountsView(store: store, onNewTransfer: {
                // Hesaplar sayfası kapanınca transfer düzenleyici açılır.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editor = .newTransfer }
            })
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(store: store, onLogout: onLogout)
        }
    }

    private var notificationInputs: NotificationInputs {
        NotificationInputs(transactions: store.transactions, limits: store.categoryLimits,
                           budgetAlerts: store.settings.budgetAlertsEnabled, reminders: store.settings.paymentRemindersEnabled,
                           horizon: store.settings.storyHorizonDays, startDay: store.settings.budgetStartDay,
                           currency: store.mainCurrency.code)
    }

    private func openCard(_ type: DashboardCardType) {
        switch type {
        case .accounts: showAccounts = true
        case .budget, .limits, .savings, .goals, .payments: selectedTab = .budget
        case .cards: selectedTab = .reports
        case .investments: showInvestments = true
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
            if store.activeAccounts.count >= 2 {
                Button {
                    editor = .newTransfer
                } label: {
                    Label(L("transfer"), systemImage: "arrow.left.arrow.right")
                }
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
    /// Bütçe ekranındaki kategori kartından hızlı gider ekleme.
    case newExpense(TransactionCategory)
    case edit(TransactionItem)
    case newTransfer

    var id: String {
        switch self {
        case .newTransfer: return "new_transfer"
        case .new(let type): return "new_\(type.rawValue)"
        case .newExpense(let category): return "new_expense_\(category.id)"
        case .edit(let item): return item.id
        }
    }
}

private struct NotificationInputs: Equatable {
    let transactions: [TransactionItem]
    let limits: [TransactionCategory: Double]
    let budgetAlerts: Bool
    let reminders: Bool
    let horizon: Int
    let startDay: Int
    let currency: String
}
