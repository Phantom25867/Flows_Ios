import MessageUI
import PhotosUI
import StoreKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Ayarlar (Android `SettingsScreen`): geri oklu başlık altında, grup başlığı olmayan düz kart listesi. Sıra Android ile
/// aynı: profil, tema, bildirimler, uygulama dili, ana para birimi, ülke, bütçe ayarları, hesaplar + yatırımlar, aile,
/// gizlilik, yedekleme ve dışa aktarma, oturum ve veriler, hakkında. Açılır kartlar dokununca altında panel açar;
/// dil, para birimi, ülke, dönem günü, yaklaşan ödemeler ve hatırlatıcı saati pencerede seçilir (`SettingsDialogs`).
struct SettingsView: View {
    @Bindable var store: FinanceStore
    let onLogout: () -> Void
    /// Hesap silme için (Firebase yapılandırılmamışsa nil).
    var auth: AuthManager? = nil
    /// Hesaplar ve Yatırımlar, Genel Bakış kartı gizlense de buradan açılabilir (Android e0d2bad).
    var onOpenAccounts: (() -> Void)? = nil
    /// Verilirse Yatırımlar satırı görünür; ekran Ayarlar'ın üstünde hemen açılır (Ayarlar'ın kapanması beklenmez).
    var onOpenInvestments: (() -> Void)? = nil
    /// Misafir modu (Android `guestMode`): yalnızca Hesap kartları (yedekleme, oturum) kilitlidir; orada CSV dışa
    /// aktarma, verileri sıfırlama ve çıkış etkin kalır. Diğer kartlar açıktır.
    var guestMode: Bool = false
    /// Bütçe sekmesinin limitler bölümünü açar.
    var onOpenLimits: (() -> Void)? = nil
    /// Sol üstteki geri oku (tam ekran açılışta sayfayı kapatan çağrı). Verilmezse ortamın `dismiss`'i kullanılır.
    var onBack: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    @Environment(\.openURL) private var openURL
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
    // Android'deki gibi bütün açılır kartlar kapalı başlar.
    @State private var themeOpen = false
    @State private var notificationsOpen = false
    @State private var budgetSettingsOpen = false
    @State private var privacyOpen = false
    @State private var backupOpen = false
    @State private var sessionOpen = false
    @State private var aboutOpen = false
    @State private var sourcesOpen = false
    /// Açık olan seçim penceresi (dil, para birimi, ülke, dönem günü, yaklaşan ödemeler, hatırlatıcı saati).
    @State private var dialog: SettingsDialogKind?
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
    /// Profil düzenleme penceresi (ad ve e-posta) ve taslakları.
    @State private var showProfileEdit = false
    @State private var nameDraft = ""
    @State private var emailDraft = ""
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GFDetailFrame(title: L("ayarlar"), onBack: close) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Group {
                        profileCard
                        themeCard
                        notificationsCard
                        languageCard
                        currencyCard
                        countryCard
                        budgetSettingsCard
                    }
                    Group {
                        if onOpenAccounts != nil || onOpenInvestments != nil {
                            accountsCard
                        }
                        if store.family != nil {
                            familyCard
                        }
                        privacyCard
                        backupCard
                        sessionCard
                        aboutCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
        }
        .overlay {
            if let dialog {
                SettingsDialogContent(kind: dialog, store: store, onClose: { self.dialog = nil },
                                      onManageLimits: manageLimitsAction)
            }
        }
        .cityEditor(isPresented: $editingCity, store: store)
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
                    close()
                    onLogout()
                }
            }
        }
        .alert(L("profili_duzenle"), isPresented: $showProfileEdit) {
            TextField(L("ad_soyad"), text: $nameDraft)
                .textContentType(.name)
            TextField(L("e_posta"), text: $emailDraft)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(L("vazgec"), role: .cancel) {}
            Button(L("kaydet")) { saveProfileEdit() }
        }
        .alert(L("hesaptan_cikis_yap"), isPresented: $confirmLogout) {
            Button(L("cikis_yap"), role: .destructive) {
                close()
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
        .mainCurrencyDialogs(store: store)
        .noticeBar(store: store, bottomPadding: 24)
    }

    /// Geri oku ve kapanan akışlar (çıkış, hesap silme, limitlere gitme) sayfayı bununla kapatır.
    private func close() {
        if let onBack { onBack() } else { dismiss() }
    }

    /// Dönem günü penceresindeki "Kategori limitlerini düzenle": pencere ve Ayarlar kapanır, Bütçe'nin limitleri açılır.
    private var manageLimitsAction: (() -> Void)? {
        guard let onOpenLimits else { return nil }
        return {
            dialog = nil
            close()
            onOpenLimits()
        }
    }

    // MARK: - Kartlar

    /// Profil kartı (Android): avatar (dokununca galeri / kamera), ortada ad (dokununca düzenle), sağda Düzenle ve çıkış.
    /// Misafirde avatar ve düzenleme kapalıdır (kilit simgesi), çıkış açıktır.
    private var profileCard: some View {
        SettingsCardBox {
            HStack(spacing: 12) {
                avatarButton
                Button(action: openProfileEdit) {
                    VStack(spacing: 2) {
                        Text(store.profileName)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(GFColor.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if guestMode { SettingsGuestLockHint() }
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(guestMode)
                HStack(spacing: 6) {
                    Button(action: openProfileEdit) {
                        Image(systemName: guestMode ? "lock.fill" : "pencil")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(GFColor.accent)
                            .frame(width: 40, height: 40)
                            .background(GFColor.surface, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(guestMode)
                    .accessibilityLabel(L("profili_duzenle"))
                    Button { confirmLogout = true } label: {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(GFColor.red)
                            .frame(width: 40, height: 40)
                            .background(GFColor.surface, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("cikis_yap"))
                }
            }
            .padding(16)
        }
    }

    /// Profil düzenleme penceresini mevcut ad ve e-postayla açar.
    private func openProfileEdit() {
        nameDraft = store.profileName
        emailDraft = store.profileEmail
        showProfileEdit = true
    }

    /// Ad boşsa kaydedilmez (Android `ProfileEditDialog`). E-posta yalnızca yerel profil alanıdır: yedeği e-postayla
    /// gönderme adresi ve Drive bağlantısındaki öneri; giriş hesabının adresi değişmez.
    private func saveProfileEdit() {
        guard let edited = SettingsChoices.profileEdit(name: nameDraft, email: emailDraft) else { return }
        store.profileName = edited.name
        store.profileEmail = edited.email
    }

    /// Avatar; Android'deki gibi dokununca galeri / kamera seçeneği açılır (misafirde kapalı).
    private var avatarButton: some View {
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
        .buttonStyle(.plain)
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
    }

    /// Tema: mod seçici ve renk temaları.
    private var themeCard: some View {
        SettingsCardBox {
            SettingsExpandableRow(symbol: "paintpalette", title: L("tema"), subtitle: L("tema_aciklama"),
                                  summary: ThemeState.shared.mode.label + " • " + ThemeState.shared.theme.label,
                                  isExpanded: $themeOpen) {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsFieldLabel(text: L("tema_modu"))
                    ThemeModeSelector()
                    SettingsFieldLabel(text: L("renk_temasi"))
                        .padding(.top, 18)
                    // Zaten seçili temaya tekrar dokunmak kartı daraltır (Android 38751fe).
                    ThemePickerGrid(onReselect: { withAnimation { themeOpen = false } })
                }
                .padding(12)
            }
        }
    }

    private var notificationsCard: some View {
        SettingsCardBox {
            SettingsExpandableRow(symbol: "bell.badge", title: L("bildirimler"), subtitle: L("butce_ve_odeme_hatirlatici"),
                                  summary: notificationsSummary, isExpanded: $notificationsOpen) {
                if !notificationsAllowed && notificationsEnabledCount > 0 {
                    SettingsSubRow(symbol: "bell.slash", title: L("bildirim_izni_kapali"),
                                   subtitle: L("uyarilarin_telefonuna_gelmesi"), value: L("izin_ver"),
                                   titleColor: GFColor.orange, action: requestNotificationAccess)
                    SettingsSubDivider()
                }
                SettingsSubSwitchRow(symbol: "bell.badge", title: L("butce_siniri_uyarilari"),
                                     subtitle: L("kategori_limitinin_80_ine"), isOn: $store.settings.budgetAlertsEnabled)
                SettingsSubDivider()
                SettingsSubSwitchRow(symbol: "repeat", title: L("odeme_hatirlaticilari"),
                                     subtitle: LP("sabit_odemeler_vadesinden_gun", store.settings.storyHorizonDays),
                                     isOn: $store.settings.paymentRemindersEnabled)
                SettingsSubDivider()
                SettingsSubSwitchRow(symbol: "clock", title: L("gunluk_hatirlatici"),
                                     subtitle: L("gunluk_hatirlatici_aciklama"), isOn: $store.settings.dailyReminderEnabled)
                if store.settings.dailyReminderEnabled {
                    SettingsSubDivider()
                    SettingsSubRow(symbol: "alarm", title: L("gonderim_saati"),
                                   value: DailyReminderSchedule.format(store.settings.dailyReminderMinutes)) {
                        dialog = .reminderTime
                    }
                }
            }
        }
    }

    private var languageCard: some View {
        SettingsCardBox {
            SettingsNavRow(symbol: "character.bubble", title: L("uygulama_dili"),
                           subtitle: SettingsDialogContent.languageLabel(LanguageState.shared.selected ?? "")) {
                dialog = .language
            }
        }
    }

    /// Ana para birimi. Altındaki döviz kuru durumu ve "Yenile" iOS'ta kalan satırdır (Android Ayarlar'ında yok;
    /// orada kur yalnızca ana birim değişim penceresinde görünür). Kalıp kalmayacağına Gökhan karar verecek.
    private var currencyCard: some View {
        SettingsCardBox {
            SettingsNavRow(symbol: "banknote", title: L("ana_para_birimi"),
                           subtitle: SettingsDialogContent.currencyLabel(store.mainCurrency)) {
                dialog = .currency
            }
            SettingsDivider()
            HStack(spacing: 12) {
                SettingsRowIcon(symbol: "arrow.left.arrow.right")
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("doviz_kurlari"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(GFColor.textPrimary)
                    Text(ratesStatus)
                        .font(.system(size: 11.5))
                        .foregroundStyle(GFColor.textSecondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(L("yenile")) {
                    Task { await store.refreshRates(force: true) }
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(store.rates.isRefreshing ? GFColor.textSecondary : GFColor.accent)
                .buttonStyle(.borderless)
                .disabled(store.rates.isRefreshing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }

    private var countryCard: some View {
        SettingsCardBox {
            SettingsNavRow(symbol: "globe", title: L("ulke"), subtitle: store.country.displayName(locale: L10n.locale)) {
                dialog = .country
            }
        }
    }

    /// Bütçe ayarları (Android: kapalıyken "Gün N" özeti): dönem başlangıcı ve yaklaşan ödemeler pencerede seçilir.
    private var budgetSettingsCard: some View {
        SettingsCardBox {
            SettingsExpandableRow(symbol: "calendar", title: L("butce_ayarlari"), subtitle: L("butce_donemi_ve_yaklasan"),
                                  summary: L("gun", store.settings.budgetStartDay), isExpanded: $budgetSettingsOpen) {
                SettingsSubRow(symbol: "calendar", title: L("butce_donem_baslangici"),
                               subtitle: L("aylik_butce_dongusunun_basladigi"),
                               value: L("gun", store.settings.budgetStartDay)) {
                    dialog = .budgetStart
                }
                SettingsSubDivider()
                SettingsSubRow(symbol: "clock", title: L("yaklasan_odemeler"),
                               subtitle: L("odemeler_karti_ve_hatirlaticilar"),
                               value: SettingsDialogContent.horizonLabel(store.settings.storyHorizonDays)) {
                    dialog = .horizon
                }
                SettingsSubDivider()
                SettingsSubSwitchRow(symbol: "repeat", title: L("tekrarlayanlari_otomatik_isle"),
                                     subtitle: L("tekrarlayanlari_otomatik_isle_aciklama"),
                                     isOn: $store.settings.autoRecordRecurring)
            }
        }
    }

    /// Hesaplar ve Yatırımlar tek kartta (Android).
    private var accountsCard: some View {
        SettingsCardBox {
            if let onOpenAccounts {
                SettingsNavRow(symbol: "wallet.pass", title: L("acc_title"), subtitle: L("acc_card_desc"), action: onOpenAccounts)
            }
            if onOpenInvestments != nil {
                SettingsNavRow(symbol: "chart.line.uptrend.xyaxis", title: L("inv_title"), subtitle: L("inv_card_desc")) {
                    showInvestments = true
                }
            }
        }
    }

    private var familyCard: some View {
        SettingsCardBox {
            SettingsNavRow(symbol: "figure.2.and.child.holdinghands", title: L("fam_title"),
                           subtitle: L("fam_settings_subtitle")) {
                showFamily = true
            }
        }
    }

    private var privacyCard: some View {
        SettingsCardBox {
            SettingsExpandableRow(symbol: "eye.slash", title: L("gizlilik"), subtitle: L("gizlilik_aciklama"),
                                  summary: privacySummary, isExpanded: $privacyOpen) {
                SettingsSubSwitchRow(symbol: "eye.slash", title: L("bakiyeleri_gizle"),
                                     subtitle: L("ana_ekranda_tutarlari_olarak"), isOn: $store.settings.hideBalances)
                SettingsSubDivider()
                // Fişten ortak market fiyatlarına isimsiz paylaşım (settings/preferences.sharePrices).
                SettingsSubSwitchRow(symbol: "storefront", title: L("share_prices_setting"),
                                     subtitle: L("share_prices_setting_desc"),
                                     isOn: Binding(get: { store.settings.sharePrices }, set: { value in
                                         store.settings.sharePrices = value
                                         store.prefs.set(true, forKey: MarketPriceRepository.shareAskedKey)
                                     }))
                SettingsSubDivider()
                // Ürün aramasında ve paylaşılan fiyatlarda kullanılan şehir (settings/preferences.city).
                SettingsSubRow(symbol: "mappin.and.ellipse", title: L("products_city"), subtitle: L("products_city_hint"),
                               value: store.settings.city.isEmpty ? L("products_all_cities") : store.settings.city) {
                    editingCity = true
                }
                SettingsSubDivider()
                // iOS'a özgü: aile kayıtlarının CSV'sini dışarıya (Drive / diğer uygulamalar) paylaşma izni; telefona
                // kaydetmek buna bağlı değildir. Açıkken de her paylaşımda ayrıca onay sorulur.
                SettingsSubSwitchRow(symbol: "square.and.arrow.up", title: L("ios_fam_share_setting"),
                                     subtitle: L("ios_fam_share_setting_desc"),
                                     isOn: Binding(get: { familyShareAllowed }, set: { value in
                                         familyShareAllowed = value
                                         store.prefs.set(value, forKey: FamilyRepository.externalShareKey)
                                     }))
                SettingsSubDivider()
                SettingsSubSwitchRow(symbol: "faceid", title: L("uygulama_kilidi"), subtitle: L("uygulama_kilidi_aciklama"),
                                     isOn: Binding(get: { store.settings.biometricLockEnabled }, set: { setLock($0) }))
            }
        }
    }

    /// Yedekleme ve dışa aktarma. Misafir modunda yalnızca CSV dışa aktarma etkindir (Android c72e936).
    private var backupCard: some View {
        SettingsCardBox {
            SettingsExpandableRow(symbol: "externaldrive", title: L("yedekleme_ve_disa_aktarma"), subtitle: backupSubtitle,
                                  isExpanded: $backupOpen) {
                SettingsSubRow(symbol: "square.and.arrow.down.on.square", title: L("yedek_olustur"),
                               subtitle: L("tum_verilerini_json_dosyasi"), locked: guestMode) { exportBackup() }
                SettingsSubDivider()
                SettingsSubRow(symbol: "envelope", title: L("yedegi_eposta_ile_gonder"),
                               subtitle: store.profileEmail.isEmpty ? L("yedek_eposta_aciklama") : store.profileEmail,
                               locked: guestMode) { emailBackup() }
                SettingsSubDivider()
                SettingsSubRow(symbol: "icloud.and.arrow.down", title: L("yedekten_geri_yukle"),
                               subtitle: L("daha_once_disa_aktarilan"), locked: guestMode) { importing = true }
                SettingsSubDivider()
                SettingsSubRow(symbol: "tablecells", title: L("csv_olarak_disa_aktar"),
                               subtitle: LP("kayit_excel_uyumlu_csv", store.transactions.count)) { exportCsv() }
                SettingsSubDivider()
                if guestMode {
                    SettingsSubRow(symbol: "externaldrive.badge.icloud", title: L("drive_baglan"),
                                   subtitle: L("drive_baglan_aciklama"), locked: true) {}
                } else {
                    driveRows
                }
            }
        }
    }

    /// Oturum ve veriler: verileri sıfırlama (misafirde de açık; verisi yalnızca bu cihazdadır), çıkış ve hesabı silme.
    private var sessionCard: some View {
        SettingsCardBox {
            SettingsExpandableRow(symbol: "person.crop.circle.badge.exclamationmark", title: L("oturum_ve_veriler"),
                                  subtitle: L("verileri_sifirla_veya_oturumu"), isExpanded: $sessionOpen) {
                SettingsSubRow(symbol: "trash", title: L("tum_verileri_sifirla"), subtitle: L("tum_islemleri_limitleri_ve"),
                               titleColor: GFColor.red) {
                    confirmReset = true
                }
                SettingsSubDivider()
                // Profil kartındaki çıkış düğmesiyle aynı onay (Android); misafirde de açık.
                SettingsSubRow(symbol: "rectangle.portrait.and.arrow.right", title: L("hesaptan_cikis_yap"),
                               subtitle: L("oturumu_kapat_ve_giris"), titleColor: GFColor.red) {
                    confirmLogout = true
                }
                if guestMode {
                    SettingsSubDivider()
                    SettingsSubRow(symbol: "person.crop.circle.badge.xmark", title: L("hesabi_sil"),
                                   subtitle: L("hesabi_sil_aciklama"), titleColor: GFColor.red, locked: true) {}
                } else if auth?.isFirebaseConfigured == true {
                    SettingsSubDivider()
                    SettingsSubRow(symbol: "person.crop.circle.badge.xmark", title: L("hesabi_sil"),
                                   subtitle: L("hesabi_sil_aciklama"), titleColor: GFColor.red) {
                        showDeleteAccount = true
                    }
                }
            }
        }
    }

    /// Hakkında (Android: tek açılır kart, alt metin sürüm): sürüm, veri kaynakları, değerlendir, geri bildirim, gizlilik.
    private var aboutCard: some View {
        SettingsCardBox {
            SettingsExpandableRow(symbol: "info.circle", title: L("hakkinda"), subtitle: appVersion, isExpanded: $aboutOpen) {
                SettingsInfoRow(symbol: "info.circle", title: L("surum"), value: appVersion)
                SettingsDivider()
                // Ücretsiz veri kaynakları; atıf zorunlu olduğundan adlar çevrilmez.
                SettingsExpandableRow(symbol: "doc.text", title: L("veri_kaynaklari"), subtitle: L("veri_kaynaklari_aciklama"),
                                      isExpanded: $sourcesOpen) {
                    SettingsSubRow(symbol: "arrow.left.arrow.right", title: "Rates By Exchange Rate API",
                                   subtitle: L("kaynak_doviz")) {
                        openURL(URL(string: "https://www.exchangerate-api.com")!)
                    }
                    SettingsSubDivider()
                    SettingsSubRow(symbol: "bitcoinsign.circle", title: "Powered by CoinGecko", subtitle: L("kaynak_kripto")) {
                        openURL(URL(string: "https://www.coingecko.com")!)
                    }
                }
                SettingsDivider()
                // App Store değerlendirmesi iOS'a özgü kalır (Android metni Google Play'i anar).
                SettingsNavRow(symbol: "star", title: L("uygulamayi_degerlendir"), subtitle: L("ios_rate_hint")) {
                    requestReview()
                }
                SettingsDivider()
                SettingsNavRow(symbol: "envelope", title: L("geri_bildirim_gonder"), subtitle: L("geri_bildirim_aciklama"),
                               action: sendFeedback)
                SettingsDivider()
                SettingsNavRow(symbol: "lock", title: L("gizlilik_politikasi"), subtitle: L("gizlilik_politikasi_aciklama")) {
                    openURL(Self.privacyPolicyURL())
                }
            }
        }
    }

    // MARK: - Davranış

    /// Kilidi açmak/kapatmak için önce kimlik doğrulanır (başkası kilidi kapatamasın).
    private func setLock(_ enabled: Bool) {
        // Cihazdan parola/biyometri kaldırıldıysa kilit zaten devreye girmez (GoFlowsApp `AppLock.isAvailable`'a bakar)
        // ve doğrulama hep başarısız olur; kapatma doğrulamasız yapılır, yoksa ayar açık takılı kalırdı. Açmak istenirse
        // Android'deki gibi önce cihazda kilit kurulması gerektiği söylenir.
        if !AppLock.isAvailable {
            if enabled {
                toast = L("ios_lock_unavailable")
            } else {
                store.settings.biometricLockEnabled = false
            }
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

    /// Google Drive: bağlı değilse tek satır, bağlıysa yedekle / otomatik / geri yükle / bağlantıyı kes (Android ile aynı).
    @ViewBuilder
    private var driveRows: some View {
        if let email = driveEmail {
            let last = DriveBackup.lastBackupAt(store.prefs)
            let needsConsent = driveAuto && DriveBackup.autoNeedsConsent(store.prefs)
            SettingsSubRow(symbol: "icloud.and.arrow.up", title: L("drive_yedekle"),
                           subtitle: driveBusy ? L("drive_isleniyor")
                               : last > 0 ? L("drive_son_yedek", email, formatDate(last)) : L("drive_yedek_yok", email)) {
                backupToDrive()
            }
            .disabled(driveBusy)
            SettingsSubDivider()
            SettingsSubSwitchRow(symbol: "arrow.triangle.2.circlepath.icloud", title: L("drive_otomatik_yedek"),
                                 subtitle: needsConsent ? L("drive_otomatik_izin_gerekli") : L("ios_drive_auto_desc", DriveBackup.autoKeep),
                                 subtitleColor: needsConsent ? GFColor.orange : nil,
                                 isOn: Binding(get: { driveAuto }, set: { value in
                                     driveAuto = value
                                     DriveBackup.setAutoEnabled(store.prefs, value)
                                 }))
                .disabled(driveBusy)
            SettingsSubDivider()
            SettingsSubRow(symbol: "arrow.down.doc", title: L("drive_geri_yukle"), subtitle: L("drive_geri_yukle_aciklama")) {
                listDriveBackups()
            }
            .disabled(driveBusy)
            SettingsSubDivider()
            SettingsSubRow(symbol: "link", title: L("drive_baglantiyi_kes"), subtitle: email) {
                confirmDriveDisconnect = true
            }
            .disabled(driveBusy)
        } else {
            SettingsSubRow(symbol: "externaldrive.badge.icloud", title: L("drive_baglan"),
                           subtitle: driveBusy ? L("drive_isleniyor") : L("drive_baglan_aciklama")) {
                connectDrive()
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

/// Sistem / Açık / Koyu için bölümlü seçici (Android `ThemeModeSelector`): seçili bölüm vurgu rengiyle dolar.
private struct ThemeModeSelector: View {
    var body: some View {
        let state = ThemeState.shared
        HStack(spacing: 4) {
            ForEach(ThemeMode.allCases) { mode in
                let selected = state.mode == mode
                Button { state.setMode(mode) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: Self.symbol(mode))
                            .font(.system(size: 13, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(mode.label)
                            .font(.system(size: 13, weight: selected ? .bold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(selected ? GFColor.onAccent : GFColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 6)
                    .background(selected ? GFColor.accent : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(GFColor.divider))
        .animation(.easeInOut(duration: 0.2), value: state.mode)
    }

    /// Android simgeleri: otomatik parlaklık, güneş, ay.
    private static func symbol(_ mode: ThemeMode) -> String {
        switch mode {
        case .SYSTEM: return "circle.lefthalf.filled"
        case .LIGHT: return "sun.max.fill"
        case .DARK: return "moon.fill"
        }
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

