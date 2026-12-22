import MessageUI
import PhotosUI
import StoreKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Ayarlar (Android `SettingsScreen`): profil, görünüm, bölgesel ayarlar, bütçe ve gizlilik, veri, hakkında.
struct SettingsView: View {
    @Bindable var store: FinanceStore
    let onLogout: () -> Void
    /// Hesap silme için (Firebase yapılandırılmamışsa nil).
    var auth: AuthManager? = nil
    /// Hesaplar ve Yatırımlar, Genel Bakış kartı gizlense de buradan açılabilir (Android e0d2bad).
    var onOpenAccounts: (() -> Void)? = nil
    /// Verilirse Yatırımlar satırı görünür; ekran Ayarlar'ın üstünde hemen açılır (Ayarlar'ın kapanması beklenmez).
    var onOpenInvestments: (() -> Void)? = nil
    /// Misafir modu (Android `guestMode`): yalnızca Hesap bölümü kilitlidir; orada CSV dışa aktarma ve
    /// profil kartındaki çıkış etkin kalır. Diğer bölümler açıktır.
    var guestMode: Bool = false
    /// Bütçe sekmesinin limitler bölümünü açar.
    var onOpenLimits: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    @State private var confirmReset = false
    @State private var confirmResetFinal = false
    @State private var confirmLogout = false
    @State private var showDeleteAccount = false
    @State private var showFamily = false
    @State private var showInvestments = false
    /// Aile kayıtlarını Drive'a / başka uygulamalara paylaşma izni (cihaza özel tercih).
    @State private var familyShareAllowed = false
    @State private var toast: String?
    @State private var shareFile: ShareFile?
    @State private var importing = false
    /// Bildirim izni var mı; yoksa ve bildirimlerden biri açıksa "Bildirim izni kapalı" satırı görünür.
    @State private var notificationsAllowed = true
    @State private var mailFile: ShareFile?
    @State private var driveEmail: String?
    @State private var driveAuto = false
    // Android'deki gibi: üst gruplar açık, içlerindeki kartlar kapalı başlar.
    @State private var appearanceOpen = true
    @State private var generalOpen = true
    @State private var budgetOpen = true
    @State private var dataOpen = true
    @State private var aboutOpen = true
    @State private var themeOpen = false
    @State private var regionalOpen = false
    @State private var notificationsOpen = false
    @State private var privacyOpen = false
    /// Gizlilik, Bütçe'den ayrı bir başlıktır (Android 38751fe).
    @State private var privacySectionOpen = true
    @State private var backupOpen = false
    @State private var sessionOpen = false
    @State private var sourcesOpen = false
    /// Seçilen geçerli yedek dosyası; onaylanınca geri yüklenir.
    @State private var pendingFileRestore: String?
    @State private var driveBusy = false
    @State private var driveFiles: [DriveBackupFile]?
    @State private var pendingDriveRestore: DriveBackupFile?
    @State private var confirmDriveDisconnect = false
    @State private var editingCity = false
    // Profil fotoğrafı: kaynak seçimi (galeri / kamera), galeri seçicisi ve kamera.
    @State private var showPhotoSource = false
    @State private var showPhotoLibrary = false
    @State private var showPhotoCamera = false
    @State private var profilePhotoItem: PhotosPickerItem?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Form {
                Group {
                Section {
                    HStack(spacing: 14) {
                        // Android'deki gibi: avatara dokununca galeri / kamera seçeneği açılır.
                        Button { showPhotoSource = true } label: {
                            ZStack(alignment: .bottomTrailing) {
                                if let photo = store.profilePhoto {
                                    ProfileAvatar(name: store.profileName, photo: photo, size: 52)
                                } else {
                                    Text(initials)
                                        .font(.title3.bold())
                                        .foregroundStyle(GFColor.onAccent)
                                        .frame(width: 52, height: 52)
                                        .background(GFColor.accent, in: Circle())
                                }
                                Image(systemName: "camera.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(GFColor.accent)
                                    .frame(width: 20, height: 20)
                                    .background(GFColor.surface, in: Circle())
                                    .overlay(Circle().stroke(GFColor.divider, lineWidth: 1))
                                    .offset(x: 2, y: 2)
                            }
                        }
                        .buttonStyle(.borderless)
                        .disabled(guestMode)
                        .accessibilityLabel(L("profil_resmini_degistir"))
                        .confirmationDialog(L("profil_resmi"), isPresented: $showPhotoSource, titleVisibility: .visible) {
                            Button(L("galeriden_sec")) { showPhotoLibrary = true }
                            Button(L("kamerayla_cek")) {
                                if CameraPhotoPicker.isSupported {
                                    showPhotoCamera = true
                                } else {
                                    toast = L("kamera_kullanilamiyor")
                                }
                            }
                            if store.profilePhoto != nil {
                                Button(L("ios_profil_resmini_kaldir"), role: .destructive) {
                                    store.setProfilePhoto(nil)
                                }
                            }
                            Button(L("kapat"), role: .cancel) {}
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            TextField(L("ad_soyad"), text: $store.profileName)
                                .font(.headline)
                                .disabled(guestMode)
                            if guestMode {
                                GuestLockHint()
                            } else {
                                Text(store.profileEmail).font(.caption).foregroundStyle(GFColor.textSecondary)
                            }
                        }
                        Spacer(minLength: 8)
                        // Çıkış, profil kartının sağında kırmızı simge olarak durur (onay uyarısı aynı).
                        Button { confirmLogout = true } label: {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                                .font(.title3)
                                .foregroundStyle(.red)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L("hesaptan_cikis_yap"))
                    }
                }

                Section {
                    if appearanceOpen {
                    DisclosureGroup(isExpanded: $themeOpen) {
                        Picker(L("tema_modu"), selection: Binding(get: { ThemeState.shared.mode }, set: { ThemeState.shared.setMode($0) })) {
                            ForEach(ThemeMode.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        VStack(alignment: .leading, spacing: 10) {
                            Text(L("renk_temasi")).font(.subheadline).foregroundStyle(GFColor.textSecondary)
                            // Zaten seçili temaya tekrar dokunmak başlığı daraltır (Android 38751fe).
                            ThemePickerGrid(onReselect: { withAnimation { themeOpen = false } })
                        }
                        .padding(.vertical, 4)
                    } label: {
                        SettingsCardLabel(title: L("tema"), subtitle: L("tema_aciklama"), symbol: "paintpalette",
                                          summary: themeOpen ? nil : ThemeState.shared.mode.label + " • " + ThemeState.shared.theme.label)
                    }
                    }
                } header: {
                    SettingsGroupHeader(title: L("gorunum"), isOpen: $appearanceOpen)
                }

                Section {
                    if generalOpen {
                    DisclosureGroup(isExpanded: $regionalOpen) {
                    Picker(L("ana_para_birimi"), selection: Binding(get: { store.mainCurrency }, set: { store.requestMainCurrency($0) })) {
                        // İlk açılışta seçilen para birimi en üstte, kalanı kullanım sırasıyla.
                        ForEach(AppCurrency.pickerOrder(pinned: store.regionSetupCurrency)) { currency in
                            Text("\(currency.symbol)  \(currency.displayName(locale: L10n.locale)) (\(currency.code))").tag(currency)
                        }
                    }
                    .pickerStyle(.navigationLink)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("doviz_kurlari")).foregroundStyle(GFColor.textPrimary)
                            Text(ratesStatus).font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                        Spacer()
                        Button(L("yenile")) {
                            Task { await store.refreshRates(force: true) }
                        }
                        .buttonStyle(.borderless)
                        .disabled(store.rates.isRefreshing)
                    }

                    Picker(L("uygulama_dili"), selection: languageBinding) {
                        Text(L("cihaz_dili", LanguageState.deviceLanguageName)).tag("")
                        ForEach(LanguageState.supported, id: \.self) { code in
                            Text(LanguageState.nativeName(code)).tag(code)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    Picker(L("ulke"), selection: Binding(get: { store.country }, set: { store.chooseCountry($0) })) {
                        // İlk açılışta seçilen ülke en üstte, kalanı alfabetik.
                        ForEach(AppCountry.sorted(for: L10n.locale).pinnedFirst(store.regionSetupCountry)) { country in
                            Text(country.displayName(locale: L10n.locale)).tag(country)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    } label: {
                        SettingsCardLabel(title: L("bolgesel_ayarlar"), subtitle: L("para_birimi_dil_ve"), symbol: "globe",
                                          summary: regionalOpen ? nil
                                            : store.country.displayName(locale: L10n.locale) + " • " + store.mainCurrency.symbol)
                    }
                    }
                } header: {
                    SettingsGroupHeader(title: L("genel_tercihler"), isOpen: $generalOpen)
                }

                if generalOpen {
                Section {
                    DisclosureGroup(isExpanded: $notificationsOpen) {
                    if !notificationsAllowed && notificationsEnabledCount > 0 {
                        Button(action: requestNotificationAccess) {
                            HStack {
                                SettingsActionLabel(title: L("bildirim_izni_kapali"), subtitle: L("uyarilarin_telefonuna_gelmesi"),
                                                    symbol: "bell.slash")
                                Spacer(minLength: 8)
                                Text(L("izin_ver")).font(.subheadline.weight(.semibold)).foregroundStyle(GFColor.orange)
                            }
                        }
                    }
                    Toggle(isOn: $store.settings.budgetAlertsEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("butce_siniri_uyarilari"))
                            Text(L("kategori_limitinin_80_ine")).font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                    Toggle(isOn: $store.settings.paymentRemindersEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("odeme_hatirlaticilari"))
                            Text(LP("sabit_odemeler_vadesinden_gun", store.settings.storyHorizonDays)).font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                    Toggle(isOn: $store.settings.dailyReminderEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("gunluk_hatirlatici"))
                            Text(L("gunluk_hatirlatici_aciklama")).font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                    if store.settings.dailyReminderEnabled {
                        Picker(L("gonderim_saati"), selection: $store.settings.dailyReminderMinutes) {
                            ForEach(DailyReminderSchedule.options, id: \.self) { minutes in
                                Text(verbatim: DailyReminderSchedule.format(minutes)).tag(minutes)
                            }
                        }
                    }
                    } label: {
                        SettingsCardLabel(title: L("bildirimler"), subtitle: L("butce_ve_odeme_hatirlatici"), symbol: "bell.badge",
                                          summary: notificationsOpen ? nil : notificationsSummary)
                    }
                }
                .tint(GFColor.accent)
                .task { notificationsAllowed = await NotificationScheduler.isAuthorized() }
                // Açılışta izin sorulmaz; bir bildirim açılınca izin yoksa burada istenir (Android d18ba73).
                .onChange(of: store.settings.budgetAlertsEnabled) { _, on in if on && !notificationsAllowed { requestNotificationAccess() } }
                .onChange(of: store.settings.paymentRemindersEnabled) { _, on in if on && !notificationsAllowed { requestNotificationAccess() } }
                .onChange(of: store.settings.dailyReminderEnabled) { _, on in if on && !notificationsAllowed { requestNotificationAccess() } }
                // iOS Ayarlar'ından izin verip dönünce satır güncellenir.
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    Task { notificationsAllowed = await NotificationScheduler.isAuthorized() }
                }
                }

                Section {
                    if budgetOpen {
                        if let onOpenAccounts {
                            Button(action: onOpenAccounts) {
                                SettingsActionLabel(title: L("acc_title"), subtitle: L("acc_card_desc"), symbol: "wallet.pass")
                            }
                        }
                        if onOpenInvestments != nil {
                            Button { showInvestments = true } label: {
                                SettingsActionLabel(title: L("inv_title"), subtitle: L("inv_card_desc"), symbol: "chart.line.uptrend.xyaxis")
                            }
                        }
                        if store.family != nil {
                            Button { showFamily = true } label: {
                                SettingsActionLabel(title: L("fam_title"), subtitle: L("fam_settings_subtitle"), symbol: "figure.2.and.child.holdinghands")
                            }
                        }
                    }
                } header: {
                    SettingsGroupHeader(title: L("butce"), isOpen: $budgetOpen)
                }

                if budgetOpen {
                // Bütçe ayarları ayrı kart yerine doğrudan Bütçe grubunda.
                Section {
                    Picker(selection: $store.settings.budgetStartDay) {
                        ForEach(1...28, id: \.self) { Text(L("gun", $0)).tag($0) }
                    } label: {
                        SettingsActionLabel(title: L("butce_donem_baslangici"), subtitle: L("aylik_butce_dongusunun_basladigi"),
                                            symbol: "calendar")
                    }
                    Picker(selection: $store.settings.storyHorizonDays) {
                        Text(L("n_3_gun")).tag(3)
                        Text(L("n_7_gun")).tag(7)
                        Text(L("tum_ay")).tag(30)
                    } label: {
                        SettingsActionLabel(title: L("yaklasan_odemeler"), subtitle: L("odemeler_karti_ve_hatirlaticilar"),
                                            symbol: "clock")
                    }
                    Toggle(isOn: $store.settings.autoRecordRecurring) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("tekrarlayanlari_otomatik_isle"))
                            Text(L("tekrarlayanlari_otomatik_isle_aciklama")).font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                    .tint(GFColor.accent)
                    Text(L("her_ayin_gunu_yeni", store.settings.budgetStartDay))
                        .font(.caption).foregroundStyle(GFColor.textSecondary)
                    if let onOpenLimits {
                        Button(L("kategori_limitlerini_duzenle")) {
                            dismiss()
                            onOpenLimits()
                        }
                        .fontWeight(.semibold)
                        .foregroundStyle(GFColor.accent)
                    }
                }
                }

                // Gizlilik ayrı bir başlıktır (Android 38751fe: "Bütçe ve Gizlilik" ikiye ayrıldı).
                Section {
                    if privacySectionOpen {
                    DisclosureGroup(isExpanded: $privacyOpen) {
                    Toggle(isOn: $store.settings.hideBalances) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("bakiyeleri_gizle"))
                            Text(L("ana_ekranda_tutarlari_olarak")).font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                    // Fişten ortak market fiyatlarına isimsiz paylaşım (settings/preferences.sharePrices).
                    Toggle(isOn: Binding(get: { store.settings.sharePrices }, set: { value in
                        store.settings.sharePrices = value
                        store.prefs.set(true, forKey: MarketPriceRepository.shareAskedKey)
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("share_prices_setting"))
                            Text(L("share_prices_setting_desc"))
                                .font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                    // Aile kayıtlarının CSV'sini dışarıya (Drive / diğer uygulamalar) paylaşma izni; telefona kaydetmek
                    // buna bağlı değildir. Açıkken de her paylaşımda ayrıca onay sorulur.
                    Toggle(isOn: Binding(get: { familyShareAllowed }, set: { value in
                        familyShareAllowed = value
                        store.prefs.set(value, forKey: FamilyRepository.externalShareKey)
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("ios_fam_share_setting"))
                            Text(L("ios_fam_share_setting_desc"))
                                .font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                    // Ürün aramasında ve paylaşılan fiyatlarda kullanılan şehir (settings/preferences.city).
                    Button { editingCity = true } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("products_city")).foregroundStyle(GFColor.textPrimary)
                                Text(L("products_city_hint")).font(.caption).foregroundStyle(GFColor.textSecondary)
                            }
                            Spacer(minLength: 8)
                            Text(store.settings.city.isEmpty ? L("products_all_cities") : store.settings.city)
                                .foregroundStyle(GFColor.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    Toggle(isOn: Binding(get: { store.settings.biometricLockEnabled }, set: { setLock($0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("uygulama_kilidi"))
                            Text(AppLock.isAvailable ? L("ios_lock_hint") : L("ios_lock_unavailable"))
                                .font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                    .disabled(!AppLock.isAvailable && !store.settings.biometricLockEnabled)
                    } label: {
                        SettingsCardLabel(title: L("gizlilik"), subtitle: L("gizlilik_aciklama"), symbol: "eye.slash",
                                          summary: privacyOpen ? nil : privacySummary)
                    }
                    }
                } header: {
                    SettingsGroupHeader(title: L("gizlilik"), isOpen: $privacySectionOpen)
                }
                .tint(GFColor.accent)

                Section {
                    if dataOpen {
                    DisclosureGroup(isExpanded: $backupOpen) {
                    // Misafir modunda bu bölümde yalnızca CSV dışa aktarma etkindir (Android c72e936).
                    Button { exportBackup() } label: {
                        SettingsActionLabel(title: L("yedek_olustur"), subtitle: L("tum_verilerini_json_dosyasi"), symbol: "square.and.arrow.down.on.square")
                    }
                    .guestLocked(guestMode)
                    Button { emailBackup() } label: {
                        SettingsActionLabel(title: L("yedegi_eposta_ile_gonder"), subtitle: store.profileEmail.isEmpty ? L("yedek_eposta_aciklama") : store.profileEmail, symbol: "envelope")
                    }
                    .guestLocked(guestMode)
                    Button { importing = true } label: {
                        SettingsActionLabel(title: L("yedekten_geri_yukle"), subtitle: L("daha_once_disa_aktarilan"), symbol: "icloud.and.arrow.down")
                    }
                    .guestLocked(guestMode)
                    Button { exportCsv() } label: {
                        SettingsActionLabel(title: L("csv_olarak_disa_aktar"), subtitle: LP("kayit_excel_uyumlu_csv", store.transactions.count),
                                            symbol: "tablecells")
                    }
                    if guestMode {
                        Button {} label: {
                            SettingsActionLabel(title: L("drive_baglan"), subtitle: L("drive_baglan_aciklama"), symbol: "externaldrive.badge.icloud")
                        }
                        .guestLocked(true)
                    } else {
                        driveRows
                    }
                    } label: {
                        SettingsCardLabel(title: L("yedekleme_ve_disa_aktarma"), subtitle: backupSubtitle, symbol: "externaldrive",
                                          summary: nil)
                    }
                    }
                } header: {
                    SettingsGroupHeader(title: L("hesap"), isOpen: $dataOpen)
                }

                if dataOpen {
                Section {
                    DisclosureGroup(isExpanded: $sessionOpen) {
                    // Misafirde de açık: verisi yalnızca bu cihazdadır.
                    Button(role: .destructive) { confirmReset = true } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("tum_verileri_sifirla"))
                            Text(L("tum_islemleri_limitleri_ve")).font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                    if guestMode {
                        Button(role: .destructive) {} label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("hesabi_sil"))
                                Text(L("hesabi_sil_aciklama")).font(.caption).foregroundStyle(GFColor.textSecondary)
                            }
                        }
                        .guestLocked(true)
                    } else if auth?.isFirebaseConfigured == true {
                        Button(role: .destructive) { showDeleteAccount = true } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("hesabi_sil"))
                                Text(L("hesabi_sil_aciklama")).font(.caption).foregroundStyle(GFColor.textSecondary)
                            }
                        }
                    }
                    } label: {
                        SettingsCardLabel(title: L("oturum_ve_veriler"), subtitle: L("verileri_sifirla_veya_oturumu"),
                                          symbol: "person.crop.circle.badge.exclamationmark", summary: nil)
                    }
                }
                }

                Section {
                    if aboutOpen {
                    HStack {
                        SettingsActionLabel(title: L("surum"), subtitle: appVersion, symbol: "info.circle")
                    }
                    Button {
                        requestReview()
                    } label: {
                        SettingsActionLabel(title: L("uygulamayi_degerlendir"), subtitle: L("ios_rate_hint"), symbol: "star")
                    }
                    Button(action: sendFeedback) {
                        SettingsActionLabel(title: L("geri_bildirim_gonder"), subtitle: L("geri_bildirim_aciklama"), symbol: "envelope")
                    }
                    Link(destination: Self.privacyPolicyURL()) {
                        SettingsActionLabel(title: L("gizlilik_politikasi"), subtitle: L("gizlilik_politikasi_aciklama"), symbol: "lock")
                    }
                    // Ücretsiz veri kaynakları; atıf zorunlu olduğundan adlar çevrilmez.
                    DisclosureGroup(isExpanded: $sourcesOpen) {
                        Link(destination: URL(string: "https://www.exchangerate-api.com")!) {
                            SettingsActionLabel(title: "Rates By Exchange Rate API", subtitle: L("kaynak_doviz"), symbol: "arrow.left.arrow.right")
                        }
                        Link(destination: URL(string: "https://www.coingecko.com")!) {
                            SettingsActionLabel(title: "Powered by CoinGecko", subtitle: L("kaynak_kripto"), symbol: "bitcoinsign.circle")
                        }
                    } label: {
                        SettingsCardLabel(title: L("veri_kaynaklari"), subtitle: L("veri_kaynaklari_aciklama"), symbol: "doc.text", summary: nil)
                    }
                    }
                } header: {
                    SettingsGroupHeader(title: L("hakkinda"), isOpen: $aboutOpen)
                }
                }
                // Satır zemini sistemden değil temadan gelir: açık temada beyaz kart üstünde koyu yazı okunur.
                .listRowBackground(GFColor.card)
            }
            .scrollContentBackground(.hidden)
            .background(GFColor.surface.ignoresSafeArea())
            .cityEditor(isPresented: $editingCity, store: store)
            .navigationTitle(L("ayarlar"))
            .navigationBarTitleDisplayMode(.inline)
            // Başlık alanı temanın zemin rengini alır: koyu temada koyu, açık temada açık. Renk pencerenin moduna göre
            // UIKit tarafından çözülür; `toolbarColorScheme` mod değişiminde eski değerde takılı kaldığı için kullanılmaz.
            .toolbarBackground(GFColor.surfaceAdaptive, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("kapat")) { dismiss() }
                }
            }
            .sheet(item: $shareFile) { file in
                ActivityView(items: [file.url]).ignoresSafeArea()
            }
            .photosPicker(isPresented: $showPhotoLibrary, selection: $profilePhotoItem, matching: .images)
            .onChange(of: profilePhotoItem) { _, item in
                guard let item else { return }
                profilePhotoItem = nil
                Task {
                    let data = try? await item.loadTransferable(type: Data.self)
                    if let data, let picked = UIImage(data: data) {
                        applyProfilePhoto(picked)
                    } else {
                        toast = L("secilen_fotograf_okunamadi")
                    }
                }
            }
            .fullScreenCover(isPresented: $showPhotoCamera) {
                CameraPhotoPicker(onPick: { image in
                    showPhotoCamera = false
                    applyProfilePhoto(image)
                }, onCancel: { showPhotoCamera = false })
                .ignoresSafeArea()
            }
            .sheet(item: $mailFile) { file in
                MailComposeView(recipient: store.profileEmail, subject: L("yedek_eposta_konu"),
                                body: L("yedek_eposta_metin"), attachment: file.url)
                    .ignoresSafeArea()
            }
            .sheet(isPresented: Binding(get: { driveFiles != nil }, set: { if !$0 { driveFiles = nil } })) {
                DriveBackupList(files: driveFiles ?? []) { file in
                    driveFiles = nil
                    pendingDriveRestore = file
                }
            }
            .alert(L("yedek_geri_yuklensin_mi"), isPresented: Binding(get: { pendingDriveRestore != nil },
                                                                      set: { if !$0 { pendingDriveRestore = nil } })) {
                Button(L("geri_yukle"), role: .destructive) {
                    if let file = pendingDriveRestore { restoreFromDrive(file) }
                }
                Button(L("vazgec"), role: .cancel) {}
            } message: {
                Text(L("yedek_geri_yukle_uyari", formatDate(pendingDriveRestore?.modifiedAtMillis ?? 0)))
            }
            .alert(L("yedek_geri_yuklensin_mi"), isPresented: Binding(get: { pendingFileRestore != nil },
                                                                      set: { if !$0 { pendingFileRestore = nil } }),
                   presenting: pendingFileRestore) { text in
                Button(L("geri_yukle"), role: .destructive) {
                    toast = store.restoreBackup(text) ? L("yedek_geri_yuklendi") : L("gecersiz_yedek_dosyasi")
                }
                Button(L("vazgec"), role: .cancel) {}
            } message: { _ in
                Text(L("yedek_dosyadan_geri_yukle_uyari"))
            }
            .alert(L("drive_baglanti_kesilsin_mi"), isPresented: $confirmDriveDisconnect) {
                Button(L("baglantiyi_kes"), role: .destructive) {
                    Task {
                        await DriveBackup.disconnect(prefs: store.prefs)
                        driveEmail = nil
                        driveAuto = false
                    }
                }
                Button(L("vazgec"), role: .cancel) {}
            } message: {
                Text(L("drive_baglanti_kes_uyari"))
            }
            .task {
                driveEmail = DriveBackup.connectedEmail(store.prefs)
                driveAuto = DriveBackup.isAutoEnabled(store.prefs)
                familyShareAllowed = store.prefs.bool(forKey: FamilyRepository.externalShareKey)
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data, .plainText]) { result in
                importBackup(result)
            }
            .alert(L("verileri_sifirla"), isPresented: $confirmReset) {
                Button(L("devam_et"), role: .destructive) { confirmResetFinal = true }
                Button(L("vazgec"), role: .cancel) {}
            } message: {
                Text(L("tum_islemler_birikimler_ve"))
            }
            .alert(L("son_onay"), isPresented: $confirmResetFinal) {
                Button(L("evet_sifirla"), role: .destructive) {
                    store.resetAllData()
                    NotificationScheduler.clearBudgetMarks(store: store)
                    toast = L("tum_veriler_sifirlandi")
                }
                Button(L("vazgec"), role: .cancel) {}
            } message: {
                Text(L("silme_islemini_onayliyor_musunuz"))
            }
            .sheet(isPresented: $showInvestments) {
                InvestmentsView(store: store)
            }
            .sheet(isPresented: $showFamily) {
                FamilyView(store: store)
            }
            .sheet(isPresented: $showDeleteAccount) {
                if let auth {
                    DeleteAccountView(store: store, auth: auth) {
                        dismiss()
                        onLogout()
                    }
                }
            }
            .alert(L("hesaptan_cikis_yap"), isPresented: $confirmLogout) {
                Button(L("cikis_yap"), role: .destructive) {
                    dismiss()
                    onLogout()
                }
                Button(L("vazgec"), role: .cancel) {}
            } message: {
                Text(L("cikis_yapmak_istiyor_musunuz"))
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 24)
                        // Mesaj değişince süre baştan başlar; iptal edilen eski görev yeni mesajı silmez.
                        .task(id: toast) {
                            try? await Task.sleep(for: .seconds(2))
                            guard !Task.isCancelled else { return }
                            self.toast = nil
                        }
                }
            }
        }
        .mainCurrencyDialogs(store: store)
        .noticeBar(store: store, bottomPadding: 24)
    }

    /// Kilidi açmak/kapatmak için önce kimlik doğrulanır (başkası kilidi kapatamasın).
    private func setLock(_ enabled: Bool) {
        // Cihazdan parola/biyometri kaldırıldıysa kilit zaten devreye girmez (GoFlowsApp `AppLock.isAvailable`'a bakar)
        // ve doğrulama hep başarısız olur; kapatma doğrulamasız yapılır, yoksa ayar açık takılı kalırdı.
        if !enabled && !AppLock.isAvailable {
            store.settings.biometricLockEnabled = false
            return
        }
        Task {
            if await AppLock.authenticate() { store.settings.biometricLockEnabled = enabled }
        }
    }

    private var backupSubtitle: String {
        // Yalnızca doğrulanan Drive yedeği gösterilir; paylaşım ve e-posta pencereleri iptal edilebilir.
        let last = DriveBackup.lastBackupAt(store.prefs)
        guard last > 0 else { return L("henuz_yedek_alinmadi") }
        let date = Date(millis: last)
        return L("son") + date.formatted(.dateTime.day().month().year().hour().minute().locale(L10n.locale))
    }

    /// Yedek dosyası geçici klasöre yazılır ve paylaşım sayfası açılır (Dosyalar'a kaydet, AirDrop, e-posta...).
    private func exportBackup() {
        if let url = writeTemporary(name: "flows_yedek.json", content: store.makeBackup()) {
            shareFile = ShareFile(url: url)
        } else {
            toast = L("yedek_olusturulamadi")
        }
    }

    /// Yedeği kendi e-posta adresine ek olarak gönderir (Android: yalnızca e-posta uygulamaları).
    private func emailBackup() {
        guard MFMailComposeViewController.canSendMail() else {
            toast = L("eposta_uygulamasi_yok")
            return
        }
        if let url = writeTemporary(name: DriveApi.backupFileName(), content: store.makeBackup()) {
            mailFile = ShareFile(url: url)
        } else {
            toast = L("yedek_olusturulamadi")
        }
    }

    @ViewBuilder
    private var driveRows: some View {
        if let email = driveEmail {
            Button { backupToDrive() } label: {
                let last = DriveBackup.lastBackupAt(store.prefs)
                SettingsActionLabel(title: L("drive_yedekle"),
                                    subtitle: driveBusy ? L("drive_isleniyor")
                                        : last > 0 ? L("drive_son_yedek", email, formatDate(last)) : L("drive_yedek_yok", email),
                                    symbol: "externaldrive.badge.icloud")
            }
            .disabled(driveBusy)
            Toggle(isOn: Binding(get: { driveAuto }, set: { value in
                driveAuto = value
                DriveBackup.setAutoEnabled(store.prefs, value)
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("drive_otomatik_yedek")).foregroundStyle(GFColor.textPrimary)
                    Text(driveAuto && DriveBackup.autoNeedsConsent(store.prefs)
                         ? L("drive_otomatik_izin_gerekli") : L("ios_drive_auto_desc", DriveBackup.autoKeep))
                        .font(.caption)
                        .foregroundStyle(driveAuto && DriveBackup.autoNeedsConsent(store.prefs) ? GFColor.orange : GFColor.textSecondary)
                }
            }
            .tint(GFColor.accent)
            .disabled(driveBusy)
            Button { listDriveBackups() } label: {
                SettingsActionLabel(title: L("drive_geri_yukle"), subtitle: L("drive_geri_yukle_aciklama"), symbol: "arrow.down.doc")
            }
            .disabled(driveBusy)
            Button { confirmDriveDisconnect = true } label: {
                SettingsActionLabel(title: L("drive_baglantiyi_kes"), subtitle: email, symbol: "link.badge.plus")
            }
            .disabled(driveBusy)
        } else {
            Button { connectDrive() } label: {
                SettingsActionLabel(title: L("drive_baglan"), subtitle: driveBusy ? L("drive_isleniyor") : L("drive_baglan_aciklama"),
                                    symbol: "externaldrive.badge.icloud")
            }
            .disabled(driveBusy)
        }
    }

    private func runDrive(_ work: @escaping @MainActor () async throws -> Void) {
        driveBusy = true
        Task {
            defer { driveBusy = false }
            do {
                try await work()
            } catch let error where DriveBackup.isCancelled(error) {
                // Kullanıcı Google penceresini kapattı.
            } catch {
                toast = DriveBackup.isNetworkError(error) ? L("drive_ag_hatasi") : L("drive_baglanti_hatasi")
            }
        }
    }

    private func connectDrive() {
        runDrive {
            driveEmail = try await DriveBackup.connect(prefs: store.prefs, hint: store.profileEmail.isEmpty ? nil : store.profileEmail)
            toast = L("drive_baglandi")
        }
    }

    private func backupToDrive() {
        runDrive {
            _ = try await DriveBackup.backup(prefs: store.prefs, json: store.makeBackup())
            toast = L("drive_yedeklendi")
        }
    }

    private func listDriveBackups() {
        runDrive {
            let files = try await DriveBackup.listBackups()
            if files.isEmpty { toast = L("drive_yedek_bulunamadi") } else { driveFiles = files }
        }
    }

    private func restoreFromDrive(_ file: DriveBackupFile) {
        runDrive {
            let text = try await DriveBackup.download(file.id)
            toast = store.restoreBackup(text) ? L("yedek_geri_yuklendi") : L("gecersiz_yedek_dosyasi")
        }
    }

    private func formatDate(_ millis: Int64) -> String {
        Date(millis: millis).formatted(.dateTime.day().month().year().hour().minute().locale(L10n.locale))
    }

    private func exportCsv() {
        // Excel'in Türkçe karakterleri doğru açması için UTF-8 BOM eklenir.
        if let url = writeTemporary(name: "flows_transactions.csv", content: "\u{FEFF}" + store.makeCsv()) {
            shareFile = ShareFile(url: url)
        } else {
            toast = L("csv_olusturulamadi")
        }
    }

    private func writeTemporary(name: String, content: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private func importBackup(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            toast = L("dosya_okunamadi")
            return
        }
        // Önce dosya doğrulanır, sonra mevcut verinin değişeceği sorulur.
        guard BackupCodec.decode(text) != nil else {
            toast = L("gecersiz_yedek_dosyasi")
            return
        }
        pendingFileRestore = text
    }

    private var notificationsEnabledCount: Int {
        [store.settings.budgetAlertsEnabled, store.settings.paymentRemindersEnabled,
         store.settings.dailyReminderEnabled].filter { $0 }.count
    }

    /// Bildirim iznini ister (Android `requestNotificationAccess`): hiç sorulmadıysa sistem penceresi açılır,
    /// daha önce reddedildiyse iOS Ayarlar'ındaki bildirim sayfası açılır. İzin gelince hatırlatıcılar kurulur.
    private func requestNotificationAccess() {
        Task {
            if let granted = await NotificationScheduler.requestAccess() {
                notificationsAllowed = granted
                if granted { await NotificationScheduler.update(store: store) }
            } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                _ = await UIApplication.shared.open(url)
            }
        }
    }

    /// Bildirimler kartının kapalıyken özeti (Android: Kapalı / Açık / n/3 açık).
    private var notificationsSummary: String {
        let count = notificationsEnabledCount
        switch count {
        case 0: return L("kapali")
        case 3: return L("acik")
        default: return L("n_3_acik", count)
        }
    }

    private var privacySummary: String {
        if store.settings.biometricLockEnabled { return L("kilit_etkin") }
        return store.settings.hideBalances ? L("gizli") : L("gorunur")
    }

    /// Gizlilik sayfası 10 dilde tek sayfadır; uygulama dili ?lang= ile iletilir, desteklenmeyen dil İngilizce açılır
    /// (Android e5e7cf6).
    private static func privacyPolicyURL() -> URL {
        let code = (L10n.locale.language.languageCode?.identifier ?? "en").lowercased()
        let supported: Set<String> = ["tr", "en", "de", "fr", "es", "pt", "it", "pl", "ja", "ko"]
        return URL(string: "https://flowsbudget.app/privacy/?lang=\(supported.contains(code) ? code : "en")")!
    }
    private static let supportEmail = "support@flowsbudget.app"

    /// Destek adresine e-posta taslağı açar (Android `sendFeedbackEmail`); gövdeye sürüm ve cihaz bilgisi eklenir.
    private func sendFeedback() {
        let device = UIDevice.current
        let body = "\n\n\n---\nFlows \(appVersion)\n\(device.systemName) \(device.systemVersion)\n\(device.model)"
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = Self.supportEmail
        components.queryItems = [URLQueryItem(name: "subject", value: L("geri_bildirim_konu")),
                                 URLQueryItem(name: "body", value: body)]
        guard let url = components.url else { return }
        UIApplication.shared.open(url) { opened in
            if !opened { toast = L("e_posta_uygulamasi_yok", Self.supportEmail) }
        }
    }

    private func applyProfilePhoto(_ image: UIImage) {
        toast = store.setProfilePhoto(image) ? L("profil_resmi_guncellendi") : L("secilen_fotograf_okunamadi")
    }

    private var initials: String {
        let parts = store.profileName.split(separator: " ").prefix(2)
        let letters = parts.compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "GF" : letters.uppercased()
    }

    /// "" cihaz dilidir; diğerleri `LanguageState.supported` kodları.
    private var languageBinding: Binding<String> {
        Binding(get: { LanguageState.shared.selected ?? "" }, set: { LanguageState.shared.select($0) })
    }

    private var ratesStatus: String {
        let repo = store.rates
        if repo.isRefreshing { return L("kurlar_guncelleniyor") }
        guard let rates = repo.rates else {
            return repo.lastRefreshFailed ? L("kurlar_alinamadi_internet_baglan") : L("kurlar_henuz_alinmadi")
        }
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.setLocalizedDateFormatFromTemplate("dMMMjjmm")
        let time = formatter.string(from: Date(millis: rates.updatedAtMillis))
        return L("guncellendi_kaynak", time, repo.lastRefreshFailed ? L("son_guncelleme_basarisiz") : "")
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "Flows \(version) (\(build))"
    }
}

/// Renk teması seçimi: her tema, etkin moddaki renkleriyle küçük bir önizleme olarak gösterilir.
private struct ThemePickerGrid: View {
    /// Zaten seçili temaya tekrar dokununca çağrılır (Ayarlar tema başlığını daraltır).
    var onReselect: () -> Void = {}

    var body: some View {
        let state = ThemeState.shared
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(AppTheme.allCases) { theme in
                let palette = theme.palette(dark: state.isDark)
                let selected = state.theme == theme
                Button {
                    if selected { onReselect() } else { state.setTheme(theme) }
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 4).fill(palette.card).frame(height: 22)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(palette.accent).frame(width: 26, height: 6).padding(.leading, 6)
                                }
                            Circle().fill(palette.income).frame(width: 10, height: 10)
                            Circle().fill(palette.expense).frame(width: 10, height: 10)
                        }
                        HStack {
                            Text(theme.label).font(.caption.weight(.semibold)).foregroundStyle(palette.textPrimary).lineLimit(1)
                            Spacer(minLength: 0)
                            if selected {
                                Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(palette.accent)
                            }
                        }
                    }
                    .padding(10)
                    .background(palette.background, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? palette.accent : palette.divider, lineWidth: selected ? 2 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(theme.label)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// Drive'daki yedeklerin listesi; biri seçilince geri yükleme onayı sorulur.
private struct DriveBackupList: View {
    let files: [DriveBackupFile]
    let onSelect: (DriveBackupFile) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(files) { file in
                Button { onSelect(file) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Date(millis: file.modifiedAtMillis).formatted(.dateTime.day().month().year().hour().minute().locale(L10n.locale)))
                            .foregroundStyle(GFColor.textPrimary)
                        Text(file.name + " · " + ByteCountFormatter.string(fromByteCount: file.sizeBytes, countStyle: .file)
                             + (DriveApi.isAutoBackup(file.name) ? " • " + L("drive_otomatik_etiket") : ""))
                            .font(.caption).foregroundStyle(GFColor.textSecondary)
                    }
                }
            }
            .navigationTitle(L("drive_yedekler"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("vazgec")) { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Yedeği ek olarak taşıyan e-posta penceresi.
private struct MailComposeView: UIViewControllerRepresentable {
    let recipient: String
    let subject: String
    let body: String
    let attachment: URL
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        if !recipient.isEmpty { controller.setToRecipients([recipient]) }
        controller.setSubject(subject)
        controller.setMessageBody(body, isHTML: false)
        if let data = try? Data(contentsOf: attachment) {
            controller.addAttachmentData(data, mimeType: "application/json", fileName: attachment.lastPathComponent)
        }
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }

        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            dismiss()
        }
    }
}

/// Paylaşılacak geçici dosya (Ayarlar'daki dışa aktarmalar ve aile CSV'si).
struct ShareFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Paylaşım sayfası (UIActivityViewController).
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Ayarlar grubunun başlığı (Android `SettingsSectionHeader`): vurgu renginde ad, dokununca açılır/kapanır.
private struct SettingsGroupHeader: View {
    let title: String
    @Binding var isOpen: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isOpen.toggle() }
        } label: {
            HStack {
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(GFColor.accent)
                Spacer()
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(GFColor.accent)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .textCase(nil)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Açılır kartın başlık satırı (Android `SettingsExpandableRow`): simge, ad, açıklama ve kapalıyken özet.
private struct SettingsCardLabel: View {
    let title: String
    let subtitle: String
    let symbol: String
    let summary: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(GFColor.accent).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(GFColor.textPrimary)
                Text(subtitle).font(.caption).foregroundStyle(GFColor.textSecondary)
            }
            Spacer(minLength: 6)
            if let summary {
                Text(summary).font(.caption).foregroundStyle(GFColor.textSecondary).lineLimit(1)
            }
        }
    }
}

private struct SettingsActionLabel: View {
    let title: String
    let subtitle: String
    let symbol: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(GFColor.accent).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(GFColor.textPrimary)
                Text(subtitle).font(.caption).foregroundStyle(GFColor.textSecondary)
            }
        }
    }
}

/// Misafir modunda kapalı satırın yanında saydam kilit simgesi ve kısa açıklama (Android `GuestLockHint`).
private struct GuestLockHint: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(GFColor.textSecondary.opacity(0.6))
            Text(L("misafir_modunda_kapali")).font(.caption2).foregroundStyle(GFColor.textSecondary).lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// Misafir modunda satırı pasifleştirir (soluk, dokunulmaz) ve sağına kilit ipucu koyar.
    @ViewBuilder
    func guestLocked(_ locked: Bool) -> some View {
        if locked {
            HStack(spacing: 8) {
                self.disabled(true).opacity(0.5)
                Spacer(minLength: 4)
                GuestLockHint()
            }
        } else {
            self
        }
    }
}
