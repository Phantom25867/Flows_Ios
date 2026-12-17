import PhotosUI
import UIKit
import SwiftUI

/// Ana ekran: alt sekmeler, üst çubuk ve ortadaki ekle düğmesi (Android `GoFlowsMainScreen`).
struct MainView: View {
    let store: FinanceStore
    let onLogout: () -> Void
    var auth: AuthManager? = nil

    enum Tab: Hashable { case overview, transactions, budget, reports }

    @State private var selectedTab: Tab = .overview
    @State private var editor: EditorRequest?
    @State private var showSettings = false
    @State private var showAccounts = false
    @State private var showInvestments = false
    @State private var showFamily = false
    @State private var showVoice = false
    @State private var showScanner = false
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var analyzingReceipt = false
    @State private var receiptError: String?
    @State private var showMarketPrices = false
    @State private var showLabelScan = false
    @State private var showNoScanCredit = false
    /// Bilinen zincir fişinde paylaşım onayı beklerken açılacak düzenleyici ve paylaşılacak fiş.
    @State private var pendingShare: PendingReceiptShare?

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                DashboardView(store: store, onSeeAll: { selectedTab = .transactions }, onEdit: { editor = .edit($0) },
                              onOpenCard: openCard, onAddLabel: { showLabelScan = true })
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
        // Buluta yazılamayan değişiklik artık sessiz kalmaz; dokununca kapanır.
        .overlay(alignment: .top) {
            if store.cloudSyncError {
                Button { store.cloudSyncError = false } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.icloud.fill").foregroundStyle(GFColor.orange)
                        Text(L("cloud_sync_error")).font(.caption).foregroundStyle(GFColor.textPrimary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: "xmark").font(.caption2).foregroundStyle(GFColor.textSecondary)
                    }
                    .padding(12)
                    .background(GFColor.card, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(GFColor.orange.opacity(0.5)))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 4)
            }
        }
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
        // Aile bütçesi (ortak alan): Genel Bakış kartından ve Ayarlar'dan açılır.
        .sheet(isPresented: $showFamily) {
            FamilyView(store: store)
        }
        .sheet(isPresented: $showAccounts) {
            AccountsView(store: store, onNewTransfer: {
                // Hesaplar sayfası kapanınca transfer düzenleyici açılır.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editor = .newTransfer }
            })
        }
        .sheet(isPresented: $showVoice) {
            VoiceInputView { text in
                // Ses sayfası kapanınca doldurulmuş düzenleyici açılır.
                let prefill = voicePrefill(for: text)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editor = .prefilled(prefill) }
            }
        }
        .fullScreenCover(isPresented: $showScanner) {
            DocumentCameraView(onScan: { image in
                showScanner = false
                analyzeReceipt(image)
            }, onCancel: { showScanner = false })
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            analyzingReceipt = true
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                if let data, let image = UIImage(data: data) {
                    analyzeReceipt(image)
                } else {
                    analyzingReceipt = false
                    receiptError = L("secilen_fotograf_okunamadi")
                }
            }
        }
        .overlay {
            if analyzingReceipt {
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView().tint(GFColor.accent).controlSize(.large)
                        Text(L("fis_analiz_ediliyor")).foregroundStyle(GFColor.textPrimary)
                    }
                    .padding(28)
                    .background(GFColor.background, in: RoundedRectangle(cornerRadius: 18))
                }
            }
        }
        .alert(receiptError ?? "", isPresented: Binding(get: { receiptError != nil }, set: { if !$0 { receiptError = nil } })) {
            Button(L("tamam"), role: .cancel) {}
        }
        // Tarama hakkı bitti: fiş taraması yerine bilgi penceresi ve "Etiket ekle".
        .alert(L("scan_credits_none_title"), isPresented: $showNoScanCredit) {
            Button(L("market_prices_add_label")) { showLabelScan = true }
            Button(L("tamam"), role: .cancel) {}
        } message: {
            Text(L("scan_credits_none_body"))
        }
        // Bilinen zincirin ilk fişinde bir kez sorulur; cevap ne olursa olsun düzenleyici sonra açılır.
        .alert(L("share_prices_ask_title"), isPresented: Binding(get: { pendingShare != nil }, set: { _ in })) {
            Button(L("share_prices_ask_no"), role: .cancel) { answerShare(false) }
            Button(L("share_prices_ask_yes")) { answerShare(true) }
        } message: {
            Text(L("share_prices_ask_body"))
        }
        .sheet(isPresented: $showMarketPrices) {
            MarketPricesView(store: store, onAddLabel: {
                // Liste kapanınca etiket akışı açılır.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { showLabelScan = true }
            })
        }
        .sheet(isPresented: $showLabelScan) {
            LabelScanView(store: store)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(store: store, onLogout: onLogout, auth: auth)
        }
        // İlk açılışta ülke ve para birimi sorulur; bu cihazda ayarı olan ya da bulutta
        // ayar belgesi bulunan hesaplara gösterilmez.
        .fullScreenCover(isPresented: Binding(get: { store.needsRegionSetup }, set: { _ in })) {
            RegionSetupView(store: store)
        }
    }

    private var notificationInputs: NotificationInputs {
        NotificationInputs(transactions: store.transactions, limits: store.categoryLimits,
                           budgetAlerts: store.settings.budgetAlertsEnabled, reminders: store.settings.paymentRemindersEnabled,
                           horizon: store.settings.storyHorizonDays, startDay: store.settings.budgetStartDay,
                           currency: store.mainCurrency.code)
    }

    /// Fiş fotoğrafındaki toplamı okur ve düzenleyiciyi açar (Android: toplam + fotoğraf, tür gider).
    /// Başarılı okumada 1 tarama hakkı harcanır; bilinen zincir fişinde fiyatlar (onaylıysa) paylaşılır.
    private func analyzeReceipt(_ image: UIImage) {
        analyzingReceipt = true
        Task {
            let outcome = await ReceiptRecognizer.analyze(image, country: store.country, currencyCode: store.mainCurrency.code)
            analyzingReceipt = false
            if outcome.result == nil { receiptError = L("fis_uzerindeki_metin_okunamadi") }
            let prefill = EditorPrefill(amount: outcome.result?.totalAmount, receiptImage: outcome.image, isAiScanned: true)
            if let result = outcome.result {
                store.marketPrices.spendScan()
                if result.chainId != nil {
                    if store.settings.sharePrices {
                        store.marketPrices.shareReceipt(result)
                    } else if !store.prefs.bool(forKey: MarketPriceRepository.shareAskedKey) {
                        // Önce paylaşım sorulur; düzenleyici cevaptan sonra açılır.
                        pendingShare = PendingReceiptShare(result: result, prefill: prefill)
                        return
                    }
                }
            }
            try? await Task.sleep(nanoseconds: 450_000_000)
            if receiptError == nil { editor = .prefilled(prefill) }
        }
    }

    /// Fiş taraması (kamera ya da galeri) öncesi hak kontrolü; hak bittiyse bilgi penceresi gösterilir.
    private func startReceiptScan(camera: Bool) {
        if camera && !DocumentCameraView.isSupported {
            receiptError = L("kamera_kullanilamiyor")
            return
        }
        Task {
            guard await store.marketPrices.hasScanCredit() else {
                showNoScanCredit = true
                return
            }
            if camera { showScanner = true } else { showPhotoPicker = true }
        }
    }

    /// Paylaşım sorusunun cevabı: bir daha sorulmaz; evetse ayar açılır ve bu fiş paylaşılır.
    private func answerShare(_ accepted: Bool) {
        guard let pending = pendingShare else { return }
        pendingShare = nil
        store.prefs.set(true, forKey: MarketPriceRepository.shareAskedKey)
        if accepted {
            store.settings.sharePrices = true
            store.marketPrices.shareReceipt(pending.result)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editor = .prefilled(pending.prefill) }
    }

    /// Söylenen cümleyi ayrıştırır (Android `handleSpokenText`).
    private func voicePrefill(for spokenText: String) -> EditorPrefill {
        let parsed = VoiceExpenseParser.parse(spokenText, languageCode: L10n.locale.identifier,
                                              mainCurrencyCode: store.mainCurrency.code)
        let title = parsed.title
            ?? store.subCategoryName(parsed.subCategoryId)
            ?? parsed.categoryId.flatMap { TransactionCategory.fromId($0)?.label }
            ?? L("harcama")
        return EditorPrefill(amount: parsed.amountText.flatMap(Double.init), title: title,
                             categoryId: parsed.categoryId, subCategoryId: parsed.subCategoryId,
                             currencyCode: parsed.currencyCode)
    }

    private func openCard(_ type: DashboardCardType) {
        switch type {
        case .accounts: showAccounts = true
        case .budget, .limits, .savings, .goals, .payments: selectedTab = .budget
        case .cards: selectedTab = .reports
        case .investments: showInvestments = true
        case .family: showFamily = true
        case .marketPrices: showMarketPrices = true
        }
    }

    @ToolbarContentBuilder
    private func topBar(title: String) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            HStack(spacing: 10) {
                AppLogo(size: 30)
                Text(title).font(.title3.bold()).foregroundStyle(GFColor.textPrimary)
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
            Button {
                showVoice = true
            } label: {
                Label(L("sesle_yaz"), systemImage: "mic.fill")
            }
            Button {
                startReceiptScan(camera: true)
            } label: {
                Label(L("fis_tara"), systemImage: "doc.text.viewfinder")
            }
            Button {
                startReceiptScan(camera: false)
            } label: {
                Label(L("galeriden_sec"), systemImage: "photo.on.rectangle")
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
                .foregroundStyle(GFColor.onAccent)
                .frame(width: 58, height: 58)
                .background(GFColor.accent, in: Circle())
                .shadow(color: GFColor.accent.opacity(0.4), radius: 10, y: 4)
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
    /// Sesle giriş veya fiş taramasından doldurulmuş yeni gider.
    case prefilled(EditorPrefill)

    var id: String {
        switch self {
        case .newTransfer: return "new_transfer"
        case .prefilled(let prefill): return "prefill_\(prefill.id)"
        case .new(let type): return "new_\(type.rawValue)"
        case .newExpense(let category): return "new_expense_\(category.id)"
        case .edit(let item): return item.id
        }
    }
}

/// Düzenleyiciye önceden yazılacak değerler (Android `openNewDraft` parametreleri).
struct EditorPrefill {
    let id = UUID()
    var amount: Double?
    var title: String?
    var categoryId: String?
    var subCategoryId: String?
    var currencyCode: String?
    /// Taranan fiş fotoğrafı: düzenleyicide gösterilir, Android'deki gibi kayda eklenmez.
    var receiptImage: UIImage?
    var isAiScanned = false
}

/// Paylaşım sorusu cevaplanınca kullanılacak fiş sonucu ve düzenleyici değerleri.
private struct PendingReceiptShare {
    let result: ReceiptScanResult
    let prefill: EditorPrefill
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
