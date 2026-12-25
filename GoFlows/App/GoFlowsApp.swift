import SwiftUI
import UIKit
import UserNotifications
import FirebaseCore
import GoogleSignIn

@main
struct GoFlowsApp: App {
    init() {
        // Firebase, ilk ekran (ve AuthManager) oluşmadan önce başlatılmalı.
        // GoogleService-Info.plist yoksa başlatılmaz; giriş ekranı kurulum uyarısı gösterir.
        if FirebaseApp.app() == nil, Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil {
            FirebaseApp.configure()
        }
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
    }

    var body: some Scene {
        WindowGroup {
            ThemedRoot()
        }
    }
}

/// Seçili tema modunu pencereye uygular; "Sistem" modunda sistemin açık/koyu durumunu `ThemeState`'e bildirir.
private struct ThemedRoot: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = ThemeState.shared
        RootView()
            .preferredColorScheme(theme.preferredScheme)
            .tint(GFColor.accent)
            .onChange(of: colorScheme, initial: true) { _, scheme in
                theme.systemDark = scheme == .dark
            }
            // Pencere düzeyinde de uygula ki açık sayfalar (sheet) da aynı modu kullansın.
            .onAppear { theme.applyToWindows() }
            // Google Drive bağlantısı: Google oturum penceresinden dönüş.
            .onOpenURL { GIDSignIn.sharedInstance.handle($0) }
    }
}

/// Uygulama aşamaları (Android `GoFlowsApp`): Splash → Login → VerifyEmail → Main.
/// Firebase'de oturum açık kullanıcı ya da misafir oturumu varsa giriş atlanır. Şifreyle açılmış ve e-postası
/// doğrulanmamış hesap ana ekrana geçemez (Google hesapları ve misafir bu kontrole girmez).
struct RootView: View {
    @State private var auth = AuthManager()
    @State private var showSplash = true
    /// Giriş ekranından gelen kullanıcı kimliğini yeni doğruladı; ayrıca kilit istenmez (Android `AppLock.unlock`).
    @State private var signedInNow = false

    var body: some View {
        ZStack {
            GFColor.background.ignoresSafeArea()
            if showSplash {
                SplashView()
                    .transition(.opacity)
            } else if auth.currentUserId != nil && auth.verificationPending {
                // Doğrulanınca ana ekran kilitsiz açılır (Android `AppLock.unlock`).
                VerifyEmailView(auth: auth)
                    .onAppear { signedInNow = true }
                    .transition(.opacity)
            } else if let userId = auth.effectiveUserId {
                // Firebase oturumu ya da misafir oturumu (hesapsız, çevrimdışı) açıksa giriş atlanır.
                // Hesap değişince ana ekranın tüm durumu sıfırdan kurulur.
                MainContainer(userId: userId, auth: auth, startsLocked: !signedInNow)
                    .id(userId)
                    .transition(.opacity)
            } else {
                LoginView(auth: auth)
                    .onAppear { signedInNow = true }
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if let notice = auth.notice {
                NoticeToast(text: notice)
                    .padding(.bottom, 48)
                    .transition(.opacity)
            }
        }
        .task(id: auth.notice) {
            // Bilgi satırı Android'deki kısa Toast gibi birkaç saniye görünür.
            guard let text = auth.notice else { return }
            UIAccessibility.post(notification: .announcement, argument: text)
            do { try await Task.sleep(for: .milliseconds(2500)) } catch { return }
            withAnimation(.easeOut(duration: 0.3)) { auth.notice = nil }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(1200))  // Android ile aynı süre
            withAnimation(.easeOut(duration: 0.3)) { showSplash = false }
            if auth.currentUserId != nil { _ = await auth.verifySessionOnServer() }
        }
    }
}

/// Kısa bilgi satırı (Android Toast karşılığı); dokunmaları engellemez.
private struct NoticeToast: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(GFColor.textPrimary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(GFColor.card, in: Capsule())
            .overlay(Capsule().stroke(GFColor.divider))
            .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
            .padding(.horizontal, 24)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Kullanıcının FinanceStore'unu kurar; veritabanı açılamazsa hatayı gösterir.
private struct MainContainer: View {
    let userId: String
    let auth: AuthManager
    @State private var store: FinanceStore?
    @State private var loadError: String?
    /// Kilit açıksa uygulama kilitli başlar; 60 saniyeden uzun arka planda kalınca yeniden kilitlenir.
    @State private var locked: Bool
    @State private var backgroundAt: ContinuousClock.Instant?
    @Environment(\.scenePhase) private var scenePhase

    init(userId: String, auth: AuthManager, startsLocked: Bool) {
        self.userId = userId
        self.auth = auth
        _locked = State(initialValue: startsLocked && AppSettings.load().biometricLockEnabled && AppLock.isAvailable)
    }

    /// Arka plana geçerken içerik örtülür; dönüşte süre dolduysa kilitlenir, dolmadıysa örtü kalkar.
    private func enteredBackground() {
        guard store?.settings.biometricLockEnabled == true, !locked else { return }
        backgroundAt = .now
        LockWindow.shared.showCover()
    }

    private func enteringForeground() {
        guard let since = backgroundAt else { return }
        backgroundAt = nil
        if ContinuousClock.now - since >= AppLock.grace && AppLock.isAvailable {
            locked = true
        } else {
            LockWindow.shared.hide()
        }
    }

    var body: some View {
        Group {
            if let store {
                MainView(store: store, onLogout: {
                    store.stopCloudSync()
                    auth.signOut()
                }, auth: auth)
                    .overlay {
                        // Kilit ekranı ayrı penceredir; o açılana kadar içerik görünmesin.
                        if locked { GFColor.background.ignoresSafeArea() }
                    }
                    .onChange(of: scenePhase) { _, phase in
                        if phase == .background && GuestSession.isGuestUser(userId) { UserDataStore.excludeGuestDefaultsFromBackup() }
                    }
            } else if let loadError {
                ContentUnavailableView(L("beklenmeyen_bir_hata_olustu"), systemImage: "exclamationmark.triangle", description: Text(loadError))
            } else {
                ProgressView()
            }
        }
        .onChange(of: locked, initial: true) { _, isLocked in
            if isLocked { LockWindow.shared.showLock { locked = false } } else { LockWindow.shared.hide() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in enteredBackground() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in enteringForeground() }
        .onDisappear {
            store?.stopCloudSync()
            LockWindow.shared.hide()
        }
        .task {
            guard store == nil else { return }
            do {
                let newStore = try FinanceStore(userId: userId)
                if let user = auth.currentUser {
                    if newStore.profileEmail.isEmpty { newStore.profileEmail = user.email ?? "" }
                    if newStore.profileName.isEmpty {
                        newStore.profileName = user.displayName ?? newStore.profileEmail.components(separatedBy: "@").first ?? ""
                    }
                }
                #if DEBUG
                StoreScreenshots.prepare(newStore)
                #endif
                store = newStore
                // Telefon, web ve Android aynı veriyi Firestore üzerinden paylaşır. Misafir oturumunda
                // hesap ve bulut yoktur; eşitleme hiç başlamaz ve ilk açılış sorusu beklemeden sorulur.
                if auth.isFirebaseConfigured && !GuestSession.isGuestUser(userId) {
                    newStore.startCloudSync()
                } else {
                    newStore.cloudSettingsSeen()
                }
                await newStore.refreshRates()
            } catch {
                loadError = error.localizedDescription
            }
        }
    }
}

/// Açılış ekranı (Android `SplashScreen.kt`): `AppSplash` görseli tam ekran gösterilir ve ekran oranına göre
/// kırpılır (logo ortada, kenarlarda yalnızca düz arka plan kesilir). Arka plan (`LaunchBackground`) görselin
/// rengiyle aynıdır; sistemin açılış ekranından geçiş fark edilmez.
struct SplashView: View {
    var body: some View {
        Color("LaunchBackground")
            .overlay {
                Image("AppSplash")
                    .resizable()
                    .scaledToFill()
                    .accessibilityLabel(Text(verbatim: "Flows"))
            }
            .clipped()
            .ignoresSafeArea()
    }
}

/// Uygulama logosu (Android `app_logo.png`).
struct AppLogo: View {
    var size: CGFloat = 36

    var body: some View {
        Image("AppLogo")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}
