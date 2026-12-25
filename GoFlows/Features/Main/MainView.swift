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
    /// Sekmeden çıkılınca artan sayaç: İşlemler, Bütçe ve Raporlar Android'deki gibi her girişte güncel dönemle,
    /// aramasız ve filtresiz açılır (eski ay, arama metni ya da yarım kalmış seçim taşınmaz).
    @State private var tabGeneration: [Tab: Int] = [:]
    @State private var budgetFocus: BudgetSection?
    @State private var editor: EditorRequest?
    @State private var showSettings = false
    @State private var showCardManager = false
    @State private var showAiHub = false
    @State private var showAccounts = false
    /// Hesaplar Ayarlar'dan açıldıysa kapanınca Ayarlar'a dönülür, ana sayfaya değil (Android 38751fe).
    @State private var returnToSettings = false
    @State private var showInvestments = false
    @State private var showFamily = false
    /// Genel Bakış kartlarının açtığı tam ekran sayfalar (Android `showSavings`, `detailSection`, `showCardSpending`).
    @State private var showSavings = false
    @State private var showCardSpending = false
    @State private var detailSection: BudgetSection?
    @State private var showVoice = false
    @State private var showScanner = false
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var analyzingReceipt = false
    @State private var receiptError: String?
    @State private var showMarketPrices = false
    @State private var showLabelScan = false
    @State private var showNoScanCredit = false
    /// Paylaşım onayı beklerken paylaşılacak fiyatlar (fiş kalemleri ya da sesli fiyat) ve sonra açılacak düzenleyici.
    @State private var pendingShare: PendingPriceShare?
    /// Kısa bilgi satırı (ör. sesli fiyat kaydedildi); birkaç saniye sonra kaybolur.
    @State private var toast: String?
    /// Günlük hatırlatıcı takvimi gün dönünce, saat dilimi değişince ya da uygulamaya dönülünce yenilensin diye.
    @State private var notificationClock = Date()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            GFTopBar(profileName: store.profileName, profilePhoto: store.profilePhoto, showCardEditIcon: selectedTab == .overview,
                     onEditCards: { showCardManager = true }, onProfile: { showSettings = true })
                .zIndex(1)
            // Sekmeler üst üste tutulur (Android'deki gibi özel alt çubuk). Genel Bakış durumunu korur; diğer sekmeler
            // terk edilince sıfırlanır (tabGeneration), Android'de sekme değişince durumları atıldığı gibi.
            ZStack {
                tabContent(.overview) {
                    DashboardView(store: store, onSeeAll: { selectedTab = .transactions }, onEdit: { editor = .edit($0) },
                                  onOpenCard: openCard, onAddLabel: { showLabelScan = true },
                                  showCardManager: $showCardManager)
                }
                tabContent(.transactions) {
                    TransactionsView(store: store, onEdit: { editor = .edit($0) })
                        .id(tabGeneration[.transactions, default: 0])
                }
                tabContent(.budget) {
                    BudgetView(store: store, onQuickAdd: { editor = .newExpense($0) }, focus: $budgetFocus)
                        .id(tabGeneration[.budget, default: 0])
                }
                tabContent(.reports) {
                    ReportsView(store: store)
                        .id(tabGeneration[.reports, default: 0])
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            GFBottomBar(selected: selectedTab, onSelect: { selectedTab = $0 },
                        onAiTap: { withAnimation(.easeOut(duration: 0.25)) { showAiHub = true } },
                        onAiLongPress: { editor = .new(.INCOME) })
                .zIndex(1)
        }
        .background(GFColor.background.ignoresSafeArea())
        .ignoresSafeArea(.keyboard, edges: .bottom)
        // Yapay zeka düğmesinin hızlı işlem paneli (Android `AiInputHubOverlay`).
        .overlay {
            if showAiHub {
                AiInputHubOverlay(
                    onDismiss: closeAiHub,
                    onReceiptScan: { closeAiHub(); startReceiptScan(camera: true) },
                    onGallery: { closeAiHub(); startReceiptScan(camera: false) },
                    onVoice: { closeAiHub(); showVoice = true },
                    onExpense: { closeAiHub(); editor = .new(.EXPENSE) },
                    onIncome: { closeAiHub(); editor = .new(.INCOME) }
                )
                .transition(.opacity)
            }
        }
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
        .overlay(alignment: .bottom) {
            if store.notice == nil, let toast {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(GFColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(GFColor.card, in: Capsule())
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 132)
                    .transition(.opacity)
                    .onTapGesture { self.toast = nil }
            }
        }
        .noticeBar(store: store, bottomPadding: 132)
        .task(id: toast) {
            guard toast != nil else { return }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation { toast = nil }
        }
        // Tekrarlayan ödemeler günü gelince kendiliğinden işlenir (açılışta ve uygulamaya dönüldüğünde).
        .task { runAutoRecord() }
        #if DEBUG
        .task { openStoreScreenshot() }
        #endif
        .onChange(of: selectedTab) { old, _ in
            if old != .overview { tabGeneration[old, default: 0] += 1 }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                runAutoRecord()
                notificationClock = Date()
            }
            // Uygulama arka plana geçince bekleyen silme kesinleşir; kapatılırsa hatırlanmadan kalmasın.
            if phase == .background { store.dismissNotice() }
        }
        .onChange(of: store.settings.autoRecordRecurring) { _, enabled in
            if enabled { runAutoRecord() }
        }
        // Bulut verisi (işlemler ve silinen otomatik kayıtlar) gelince bir kez daha bakılır.
        .onChange(of: store.autoRecordReady) { _, ready in
            if ready { runAutoRecord() }
        }
        // Portföy kartı güncel kalsın diye fiyatlar açılışta (15 dk'dan eskiyse) yenilenir.
        .task(id: store.assets.map(\.id)) { await store.refreshPrices() }
        // Gece yarısı ve saat dilimi değişiminde sistem bu bildirimi gönderir.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            notificationClock = Date()
        }
        // Bildirimler: işlemler, limitler, bildirim ayarları, gün, saat dilimi ya da dil değişince yeniden kurulur.
        .task(id: notificationInputs) {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            await NotificationScheduler.update(store: store)
        }
        // Düzenleyici Android gibi tüm alanı örten tam ekran sayfadır (A3).
        .fullScreenCover(item: $editor) { request in
            switch request {
            case .newTransfer:
                TransferEditorView(store: store, existing: nil)
            case .edit(let item) where item.type == .TRANSFER:
                TransferEditorView(store: store, existing: item)
            default:
                TransactionEditorView(store: store, request: request)
            }
        }
        // Ayarlar, Hesaplar, Yatırımlar ve Aile Android gibi geri oklu tam ekran sayfalardır (A2).
        .fullScreenCover(isPresented: $showInvestments) {
            InvestmentsView(store: store)
        }
        // Birikim ve Finansal Hedefler kartları: Birikim ekranı (Android `SavingsScreen`).
        .fullScreenCover(isPresented: $showSavings) {
            SavingsView(store: store, onBack: { showSavings = false })
        }
        // Kredi Kartı Harcaması kartı (Android `CreditCardSpendingScreen`).
        .fullScreenCover(isPresented: $showCardSpending) {
            CreditCardSpendingView(store: store, onBack: { showCardSpending = false })
        }
        // Ödemeler ve Kategori Limitleri kartları: yalnızca o bölümü gösteren Bütçe sayfası (Android `DashboardDetailFrame`).
        .fullScreenCover(item: $detailSection) { section in
            GFDetailFrame(title: section == .limits ? L("kategori_limitleri") : L("odemeler"),
                          onBack: { detailSection = nil }) {
                BudgetView(store: store, onQuickAdd: { category in
                    // Tam ekran sayfanın üstünde düzenleyici açılamaz: önce sayfa kapanır, sonra düzenleyici açılır.
                    detailSection = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editor = .newExpense(category) }
                }, focus: .constant(nil), onlySection: section)
            }
        }
        // Aile bütçesi (ortak alan): Genel Bakış kartından ve Ayarlar'dan açılır.
        .fullScreenCover(isPresented: $showFamily) {
            FamilyView(store: store)
        }
        .fullScreenCover(isPresented: $showAccounts, onDismiss: {
            guard returnToSettings else { return }
            returnToSettings = false
            // Transfer düzenleyici açılacaksa Ayarlar'a dönülmez.
            guard editor == nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { if editor == nil { showSettings = true } }
        }) {
            AccountsView(store: store, onNewTransfer: {
                // Hesaplar sayfası kapanınca transfer düzenleyici açılır (Ayarlar'a dönülmez).
                returnToSettings = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editor = .newTransfer }
            })
        }
        .fullScreenCover(isPresented: $showVoice) {
            VoiceInputView { text in
                // Ses sayfası kapanınca doldurulmuş düzenleyici açılır.
                let prefill = voicePrefill(for: text)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editor = .prefilled(prefill) }
            }
        }
        .fullScreenCover(isPresented: $showScanner) {
            DocumentCameraView(onScan: { image in
                showScanner = false
                analyzeReceipt(image, fromCamera: true)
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
                    analyzeReceipt(image, fromCamera: false)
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
            Button(L("kapat"), role: .cancel) {}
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
        .fullScreenCover(isPresented: $showSettings) {
            SettingsView(store: store, onLogout: onLogout, auth: auth,
                         onOpenAccounts: { returnToSettings = true; openFromSettings { showAccounts = true } },
                         onOpenInvestments: { openFromSettings { showInvestments = true } },
                         guestMode: auth?.isGuest ?? false,
                         onOpenLimits: { openBudget(.limits) })
        }
        // İlk açılışta (bu cihazda ayarı yoksa) ülke ve para birimi sorulur; bulutta ayar olsa da sorulur
        // (Android 1da2114). Soru, bulut ayarının sunucudan ilk yanıtı gelene kadar gösterilmez ki hemen
        // kapanmasın; çevrimdışıysa 5 sn sonra yine de sorulur.
        .fullScreenCover(isPresented: Binding(get: { store.needsRegionSetup && store.cloudSettingsChecked }, set: { _ in })) {
            RegionSetupView(store: store)
        }
        // Ayarlar açıkken aynı pencereleri Ayarlar gösterir.
        .mainCurrencyDialogs(store: store, isActive: !showSettings)
        .task {
            guard store.needsRegionSetup, !store.cloudSettingsChecked else { return }
            try? await Task.sleep(for: .seconds(5))
            store.cloudSettingsSeen()
        }
    }

    private var notificationInputs: NotificationInputs {
        NotificationInputs(transactions: store.transactions, limits: store.categoryLimits, monthlyLimit: store.monthlyLimit,
                           budgetAlerts: store.settings.budgetAlertsEnabled, reminders: store.settings.paymentRemindersEnabled,
                           horizon: store.settings.storyHorizonDays, startDay: store.settings.budgetStartDay,
                           currency: store.mainCurrency.code,
                           dailyReminder: store.settings.dailyReminderEnabled, dailyMinutes: store.settings.dailyReminderMinutes,
                           day: Calendar.current.startOfDay(for: notificationClock).millis,
                           timeZone: TimeZone.current.identifier, language: L10n.languageCode)
    }

    /// Fiş fotoğrafındaki toplamı okur ve düzenleyiciyi açar (Android: toplam + fotoğraf, tür gider).
    /// Başarılı okumada 1 tarama hakkı harcanır; bilinen zincir fişinde fiyatlar (onaylıysa) paylaşılır.
    /// Kamerayla çekilen fiş okunamasa da düzenleyici fotoğrafla, tutar boş açılır (Android `ReceiptScanScreen`);
    /// galeriden seçilen fotoğrafta Android gibi hata gösterilir.
    private func analyzeReceipt(_ image: UIImage, fromCamera: Bool) {
        analyzingReceipt = true
        Task {
            let outcome = await ReceiptRecognizer.analyze(image, country: store.country, currencyCode: store.mainCurrency.code)
            analyzingReceipt = false
            if outcome.result == nil && !fromCamera { receiptError = L("fis_uzerindeki_metin_okunamadi") }
            let prefill = EditorPrefill.receipt(outcome.result, image: outcome.image)
            if let result = outcome.result {
                // Fişten hiçbir şey okunamadıysa tarama hakkı harcanmaz (Android ile aynı).
                if result.totalAmount != nil || !result.items.isEmpty { store.marketPrices.spendScan() }
                // Fiş kalemleri (paylaşılsın ya da paylaşılmasın) telefonda 30 gün tutulur.
                let items = store.marketPrices.recordReceipt(result)
                if result.chainId != nil && !items.isEmpty {
                    if store.settings.sharePrices {
                        store.marketPrices.sharePriceItems(items, city: store.settings.city)
                    } else if !store.prefs.bool(forKey: MarketPriceRepository.shareAskedKey) {
                        // Önce paylaşım sorulur; düzenleyici cevaptan sonra açılır.
                        pendingShare = PendingPriceShare(items: items, prefill: prefill)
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

    /// Paylaşım sorusunun cevabı: bir daha sorulmaz; evetse ayar açılır ve bekleyen fiyatlar paylaşılır.
    private func answerShare(_ accepted: Bool) {
        guard let pending = pendingShare else { return }
        pendingShare = nil
        store.prefs.set(true, forKey: MarketPriceRepository.shareAskedKey)
        if accepted {
            store.settings.sharePrices = true
            store.marketPrices.sharePriceItems(pending.items, city: store.settings.city)
        }
        if let prefill = pending.prefill {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editor = .prefilled(prefill) }
        }
    }

    /// Sesli harcama kaydedilince: cümlede market, ürün ve tutar varsa fiyat telefona kaydedilir; ayar açıksa
    /// havuza da gider (source 'voice', hak yok). Ayar hiç sorulmadıysa bir kez sorulur.
    private func recordVoicePrice(_ price: VoicePriceItem, saved: TransactionItem) {
        guard saved.type == .EXPENSE else { return }
        let item = store.marketPrices.recordVoice(price, saved: saved)
        withAnimation { toast = L("voice_price_saved", price.productName) }
        if store.settings.sharePrices {
            store.marketPrices.sharePriceItems([item], city: store.settings.city)
        } else if !store.prefs.bool(forKey: MarketPriceRepository.shareAskedKey) {
            // Düzenleyici kapandıktan sonra sorulur (sayfa kapanırken pencere açılamaz).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                pendingShare = PendingPriceShare(items: [item], prefill: nil)
            }
        }
    }

    /// Söylenen cümleyi ayrıştırır (Android `handleSpokenText`).
    private func voicePrefill(for spokenText: String) -> EditorPrefill {
        let parsed = VoiceExpenseParser.parse(spokenText, languageCode: L10n.locale.identifier,
                                              mainCurrencyCode: store.mainCurrency.code)
        // Açıklama söylenmediyse başlık boş kalır; gösterilirken güncel dildeki kategori adı kullanılır (Android #56).
        let title = parsed.title
        var prefill = EditorPrefill(amount: parsed.amountText.flatMap(Double.init), title: title,
                                    categoryId: parsed.categoryId, subCategoryId: parsed.subCategoryId,
                                    currencyCode: parsed.currencyCode)
        prefill.type = parsed.isIncome ? .INCOME : .EXPENSE
        // "Migros, süt, 70 TL": harcama kaydedilince ürün fiyatı da kaydedilir (gelirde değil).
        if !parsed.isIncome,
           let price = VoiceExpenseParser.parseVoicePriceItem(spokenText, languageCode: L10n.locale.identifier,
                                                               mainCurrencyCode: store.mainCurrency.code) {
            prefill.onSaved = { recordVoicePrice(price, saved: $0) }
        }
        return prefill
    }

    private var isGuest: Bool { GuestSession.isGuestUser(store.userId) }

    private func openCard(_ type: DashboardCardType) {
        switch type {
        case .accounts: showAccounts = true
        // Kart, Bütçe sekmesinin ilgili bölümünü açar (Android `BudgetSection`).
        case .budget: openBudget(.top)
        // Bu kartlar kendi tam ekran sayfalarını açar (Android `GoFlowsMainScreen`).
        case .limits: detailSection = .limits
        case .savings, .goals: showSavings = true
        case .payments: detailSection = .recurring
        case .cards: showCardSpending = true
        case .investments: showInvestments = true
        // Misafir hesapsızdır: aile ve ortak fiyatlar bulut özellikleridir, bu yüzden kapalıdır.
        case .family where isGuest, .marketPrices where isGuest: withAnimation { toast = L("misafir_modunda_kapali") }
        case .family: showFamily = true
        case .marketPrices: showMarketPrices = true
        }
    }

    private func openBudget(_ section: BudgetSection) {
        selectedTab = .budget
        budgetFocus = section
    }

    /// Bir sekmenin içeriği: seçili değilse gizli kalır ama durumu korunur.
    private func tabContent<Content: View>(_ tab: Tab, @ViewBuilder content: () -> Content) -> some View {
        let isSelected = selectedTab == tab
        let root = content()
        return NavigationStack {
            root.toolbar(.hidden, for: .navigationBar)
        }
        .opacity(isSelected ? 1 : 0)
        .allowsHitTesting(isSelected)
        .accessibilityHidden(!isSelected)
    }

    #if DEBUG
    /// Mağaza ekran görüntüsü alınırken istenen ekranı açar (bkz. `StoreScreenshots`).
    private func openStoreScreenshot() {
        switch StoreScreenshots.screen {
        case "islemler": selectedTab = .transactions
        case "butce": selectedTab = .budget
        case "raporlar": selectedTab = .reports
        case "birikim": showSavings = true
        case "hesaplar": showAccounts = true
        case "ekle": showAiHub = true
        default: break
        }
    }
    #endif

    private func runAutoRecord() {
        let count = store.autoRecordRecurring()
        if count > 0 { withAnimation { toast = L("tekrarlayan_otomatik_islendi", count) } }
        // Drive otomatik yedeği (açıksa ve son yedek 20 saatten eskiyse); Android'de günlük arka plan işi.
        Task { await DriveBackup.runAutoBackupIfDue(prefs: store.prefs, makeJson: store.makeBackup) }
    }

    /// Ayarlar kapanınca başka bir sayfa açar (iki sayfa aynı anda açılamaz).
    private func openFromSettings(_ open: @escaping () -> Void) {
        showSettings = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: open)
    }

    private func closeAiHub() {
        withAnimation(.easeOut(duration: 0.2)) { showAiHub = false }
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
    /// Sesle gelir söylendiyse .INCOME; tarama ve sesli harcamada .EXPENSE.
    var type: TransactionType = .EXPENSE
    /// Taranan fiş fotoğrafı: düzenleyicide gösterilir, kaydedilince cihazda saklanır (`ReceiptImageStore`).
    var receiptImage: UIImage?
    var isAiScanned = false
    /// Fişte açıkça yazan ödeme yöntemi; nil ise düzenleyicinin varsayılanı.
    var paymentMethod: PaymentMethod? = nil
    /// Fişte alınan ürünler ("Süt, Ekmek, Sigara"); açıklama alanına yazılır.
    var note: String? = nil
    /// Yeni kayıt kaydedilince çağrılır (sesli harcamadan ürün fiyatı kaydı için); vazgeçilirse çağrılmaz.
    var onSaved: ((TransactionItem) -> Void)? = nil
}

extension EditorPrefill {
    /// Fişten düzenleyiciye yalnızca fişte gerçekten okunanlar taşınır (Android `receiptCaptureOf`):
    /// toplam, mağaza adı, uygulamanın desteklediği para birimi, kategori ve ödeme yöntemi.
    static func receipt(_ result: ReceiptScanResult?, image: UIImage) -> EditorPrefill {
        var prefill = EditorPrefill(amount: result?.totalAmount, receiptImage: image, isAiScanned: true)
        guard let result else { return prefill }
        let merchant = result.merchantName.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.merchantDetected && !merchant.isEmpty { prefill.title = merchant }
        if result.currencyDetected && AppCurrency.fromCode(result.currencyCode) != nil { prefill.currencyCode = result.currencyCode }
        if result.suggestedCategory != .GENERAL { prefill.categoryId = result.suggestedCategory.id }
        if result.paymentMethodDetected { prefill.paymentMethod = result.paymentMethod }
        let products = ReceiptProducts.summary(result.items) { L("ios_product_\($0)") }
        if !products.isEmpty { prefill.note = products }
        return prefill
    }
}

/// Paylaşım sorusu cevaplanınca paylaşılacak fiyatlar ve (fişte) sonra açılacak düzenleyici.
private struct PendingPriceShare {
    let items: [LocalPriceItem]
    let prefill: EditorPrefill?
}

private struct NotificationInputs: Equatable {
    let transactions: [TransactionItem]
    let limits: [TransactionCategory: Double]
    let monthlyLimit: Double
    let budgetAlerts: Bool
    let reminders: Bool
    let horizon: Int
    let startDay: Int
    let currency: String
    let dailyReminder: Bool
    let dailyMinutes: Int
    /// Bugünün başlangıcı: önceden kurulan günler kayarak yenilenir (uygulama 7 günden uzun açılmazsa bile
    /// her dönüşte yeniden doldurulur).
    let day: Int64
    let timeZone: String
    /// Bildirim metinleri kurulurken çevrilir; uygulama içinde dil değişince yeniden yazılır.
    let language: String
}
