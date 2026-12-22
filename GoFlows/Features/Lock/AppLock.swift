import LocalAuthentication
import SwiftUI
import UIKit

/// Face ID / Touch ID / cihaz parolası ile uygulama kilidi (iOS'a özgü; Android'de `biometricLockEnabled` ayarının karşılığı).
enum AppLock {
    /// Galeri, kamera veya paylaşım gibi kısa çıkışlarda yeniden kilitlenmemek için tanınan süre (Android ile aynı).
    static let grace: Duration = .seconds(60)

    /// Cihazda kimlik doğrulama (biyometri veya parola) kurulu mu?
    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    /// Biyometri türüne göre simge.
    static var symbol: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .touchID: return "touchid"
        case .opticID: return "opticid"
        default: return "faceid"
        }
    }

    /// Kimlik doğrular; biyometri başarısızsa cihaz parolasına düşer.
    static func authenticate() async -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = L("vazgec")
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("kimligini_dogrula"))) ?? false
    }
}

/// Kilit ekranı: açılışta ve uygulama arka plandan döndüğünde gösterilir.
struct LockScreen: View {
    let onUnlock: () -> Void
    @State private var authenticating = false
    /// Uygulama öne gelince bir kez kendiliğinden sorulur; vazgeçilirse düğme beklenir.
    @State private var shouldPrompt = true

    var body: some View {
        ZStack {
            GFColor.background.ignoresSafeArea()
            LinearGradient(colors: [GFColor.accent.opacity(0.12), .clear], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer()
                AppLogo(size: 76)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(GFColor.onAccent)
                            .frame(width: 28, height: 28)
                            .background(GFColor.accent, in: Circle())
                            .offset(x: 8, y: 8)
                    }
                Text(L("kilit_baslik")).font(.system(size: 22, weight: .bold)).foregroundStyle(GFColor.textPrimary)
                    .padding(.top, 28)
                Text(L("kilit_aciklama")).font(.system(size: 14)).foregroundStyle(GFColor.textSecondary)
                    .padding(.top, 8)
                Spacer()
                Button {
                    Task { await unlock() }
                } label: {
                    Label(L("kilidi_ac"), systemImage: AppLock.symbol)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(GFColor.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(GFColor.accent, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .disabled(authenticating)
            }
            .multilineTextAlignment(.center)
            .padding(24)
        }
        .task { promptIfActive() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in promptIfActive() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in shouldPrompt = true }
    }

    private func promptIfActive() {
        guard shouldPrompt, UIApplication.shared.applicationState == .active else { return }
        shouldPrompt = false
        Task { await unlock() }
    }

    private func unlock() async {
        guard !authenticating else { return }
        authenticating = true
        defer { authenticating = false }
        if await AppLock.authenticate() { onUnlock() }
    }
}

/// Kilit ekranını kendi penceresinde gösterir: kilitlenmeden önce açık kalan sayfaların (işlem düzenleyici, Ayarlar)
/// da üstünü örter. Kısa süre arka plandayken yalnızca boş zemin gösterilir ki uygulama geçiş ekranında içerik görünmesin.
@MainActor
final class LockWindow {
    static let shared = LockWindow()

    private var window: UIWindow?
    private weak var previousKeyWindow: UIWindow?

    private init() {}

    func showLock(onUnlock: @escaping () -> Void) {
        present(UIHostingController(rootView: AnyView(LockScreen(onUnlock: onUnlock))))
    }

    func showCover() {
        guard window == nil else { return }
        present(UIHostingController(rootView: AnyView(GFColor.background.ignoresSafeArea())))
    }

    func hide() {
        guard let window else { return }
        window.isHidden = true
        self.window = nil
        previousKeyWindow?.makeKey()
    }

    private func present(_ controller: UIViewController) {
        if let window {
            window.rootViewController = controller
            return
        }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        previousKeyWindow = scene.keyWindow
        previousKeyWindow?.endEditing(true)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window
        ThemeState.shared.applyToWindows()
    }
}
