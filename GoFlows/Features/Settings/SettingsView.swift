import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Ayarlar (Android `SettingsScreen`): profil, bölgesel ayarlar, bütçe, gizlilik, kurlar, veri ve oturum.
struct SettingsView: View {
    @Bindable var store: FinanceStore
    let onLogout: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false
    @State private var confirmResetFinal = false
    @State private var confirmLogout = false
    @State private var toast: String?
    @State private var shareFile: ShareFile?
    @State private var importing = false
    @State private var notificationsDenied = false
    @AppStorage("goflows_last_backup_at") private var lastBackupAt: Double = 0

    var body: some View {
        NavigationStack {
            Form {
                Section(L("hesap")) {
                    HStack(spacing: 14) {
                        Text(initials)
                            .font(.title3.bold())
                            .foregroundStyle(.black)
                            .frame(width: 52, height: 52)
                            .background(GFColor.green, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            TextField(L("ad_soyad"), text: $store.profileName)
                                .font(.headline)
                            Text(store.profileEmail).font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                }

                Section {
                    Picker(L("ana_para_birimi"), selection: Binding(get: { store.mainCurrency }, set: { store.setMainCurrency($0) })) {
                        ForEach(AppCurrency.sorted(for: L10n.locale)) { currency in
                            Text("\(currency.symbol)  \(currency.displayName(locale: L10n.locale))").tag(currency)
                        }
                    }
                    .pickerStyle(.navigationLink)

                    Picker(L("ulke"), selection: Binding(get: { store.country }, set: { store.setCountry($0) })) {
                        ForEach(AppCountry.sorted(for: L10n.locale)) { country in
                            Text(country.displayName(locale: L10n.locale)).tag(country)
                        }
                    }
                    .pickerStyle(.navigationLink)

                    Button {
                        // iOS'ta uygulama dili Ayarlar > GoFlows > Dil üzerinden seçilir.
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: {
                        HStack {
                            Text(L("uygulama_dili")).foregroundStyle(.white)
                            Spacer()
                            Text(L10n.locale.localizedString(forLanguageCode: L10n.languageCode)?.capitalized(with: L10n.locale) ?? L10n.languageCode)
                                .foregroundStyle(GFColor.textSecondary)
                            Image(systemName: "arrow.up.forward.app").foregroundStyle(GFColor.textSecondary)
                        }
                    }
                } header: {
                    Text(L("bolgesel_ayarlar"))
                } footer: {
                    Text(L("farkli_para_birimindeki_islemler"))
                }

                Section {
                    Picker(L("butce_donem_baslangici"), selection: $store.settings.budgetStartDay) {
                        ForEach(1...28, id: \.self) { Text(L("gun", $0)).tag($0) }
                    }
                    Picker(L("yaklasan_odemeler"), selection: $store.settings.storyHorizonDays) {
                        Text(L("n_3_gun")).tag(3)
                        Text(L("n_7_gun")).tag(7)
                        Text(L("tum_ay")).tag(30)
                    }
                } header: {
                    Text(L("butce_ayarlari"))
                } footer: {
                    Text(L("her_ayin_gunu_yeni", store.settings.budgetStartDay))
                }

                Section {
                    if notificationsDenied {
                        Button {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                        } label: {
                            SettingsActionLabel(title: L("bildirim_izni_kapali"), subtitle: L("uyarilarin_telefonuna_gelmesi"),
                                                symbol: "bell.slash")
                        }
                    }
                    Toggle(isOn: $store.settings.budgetAlertsEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("butce_siniri_uyarilari"))
                            Text(L("kategori_limitine_yaklasildigind")).font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                    Toggle(isOn: $store.settings.paymentRemindersEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("odeme_hatirlaticilari"))
                            Text(L("yaklasan_sabit_odemeler")).font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                } header: {
                    Text(L("bildirimler"))
                }
                .tint(GFColor.green)
                .task { notificationsDenied = await NotificationScheduler.isDenied() }

                Section {
                    Toggle(L("bakiyeleri_gizle"), isOn: $store.settings.hideBalances)
                    Toggle(isOn: Binding(get: { store.settings.biometricLockEnabled }, set: { setLock($0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("uygulama_kilidi"))
                            Text(AppLock.isAvailable ? L("ios_lock_hint") : L("ios_lock_unavailable"))
                                .font(.caption).foregroundStyle(GFColor.textSecondary)
                        }
                    }
                    .disabled(!AppLock.isAvailable && !store.settings.biometricLockEnabled)
                } header: {
                    Text(L("gizlilik"))
                } footer: {
                    Text(L("ana_ekranda_tutarlari_olarak"))
                }

                Section(L("doviz_kurlari")) {
                    HStack {
                        Text(ratesStatus).font(.footnote).foregroundStyle(GFColor.textSecondary)
                        Spacer()
                        Button(L("yenile")) {
                            Task { await store.refreshRates(force: true) }
                        }
                        .disabled(store.rates.isRefreshing)
                    }
                }

                Section {
                    Button { exportBackup() } label: {
                        SettingsActionLabel(title: L("yedek_olustur"), subtitle: backupSubtitle, symbol: "square.and.arrow.down.on.square")
                    }
                    Button { importing = true } label: {
                        SettingsActionLabel(title: L("yedekten_geri_yukle"), subtitle: L("daha_once_disa_aktarilan"), symbol: "icloud.and.arrow.down")
                    }
                    Button { exportCsv() } label: {
                        SettingsActionLabel(title: L("csv_olarak_disa_aktar"), subtitle: LP("kayit_excel_uyumlu_csv", store.transactions.count),
                                            symbol: "tablecells")
                    }
                } header: {
                    Text(L("yedekleme_ve_disa_aktarma"))
                }

                Section {
                    Button(L("tum_verileri_sifirla"), role: .destructive) { confirmReset = true }
                    Button(L("hesaptan_cikis_yap"), role: .destructive) { confirmLogout = true }
                } header: {
                    Text(L("veri_ve_yedekleme"))
                } footer: {
                    Text(L("verileri_sifirla_veya_oturumu"))
                }

                Section {
                    Text(appVersion).font(.caption).foregroundStyle(GFColor.textSecondary)
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .background(GFColor.surface.ignoresSafeArea())
            .navigationTitle(L("ayarlar"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("kapat")) { dismiss() }
                }
            }
            .sheet(item: $shareFile) { file in
                ActivityView(items: [file.url]).ignoresSafeArea()
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data, .plainText]) { result in
                importBackup(result)
            }
            .alert(L("verileri_sifirla"), isPresented: $confirmReset) {
                Button(L("devam_et"), role: .destructive) { confirmResetFinal = true }
                Button(L("vazgec"), role: .cancel) {}
            } message: {
                Text(L("tum_islemleri_limitleri_ve"))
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
                        .task {
                            try? await Task.sleep(for: .seconds(2))
                            self.toast = nil
                        }
                }
            }
        }
    }

    /// Kilidi açmak/kapatmak için önce kimlik doğrulanır (başkası kilidi kapatamasın).
    private func setLock(_ enabled: Bool) {
        Task {
            if await AppLock.authenticate() { store.settings.biometricLockEnabled = enabled }
        }
    }

    private var backupSubtitle: String {
        guard lastBackupAt > 0 else { return L("tum_verilerini_json_dosyasi") }
        let date = Date(timeIntervalSince1970: lastBackupAt / 1000)
        return L("son") + date.formatted(.dateTime.day().month().year().hour().minute().locale(L10n.locale))
    }

    /// Yedek dosyası geçici klasöre yazılır ve paylaşım sayfası açılır (Dosyalar'a kaydet, AirDrop, e-posta...).
    private func exportBackup() {
        if let url = writeTemporary(name: "goflows_yedek.json", content: store.makeBackup()) {
            shareFile = ShareFile(url: url)
            lastBackupAt = Double(Int64.nowMillis)
        } else {
            toast = L("yedek_olusturulamadi")
        }
    }

    private func exportCsv() {
        // Excel'in Türkçe karakterleri doğru açması için UTF-8 BOM eklenir.
        if let url = writeTemporary(name: "goflows_islemler.csv", content: "\u{FEFF}" + store.makeCsv()) {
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
        toast = store.restoreBackup(text) ? L("yedek_geri_yuklendi") : L("gecersiz_yedek_dosyasi")
    }

    private var initials: String {
        let parts = store.profileName.split(separator: " ").prefix(2)
        let letters = parts.compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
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
        return L("guncellendi_kaynak", time, ExchangeRateRepository.sourceName, repo.lastRefreshFailed ? L("son_guncelleme_basarisiz") : "")
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "GoFlows \(version) (\(build))"
    }
}

private struct ShareFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Paylaşım sayfası (UIActivityViewController).
private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct SettingsActionLabel: View {
    let title: String
    let subtitle: String
    let symbol: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(GFColor.green).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.white)
                Text(subtitle).font(.caption).foregroundStyle(GFColor.textSecondary)
            }
        }
    }
}
