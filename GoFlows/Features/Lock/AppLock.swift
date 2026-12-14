import LocalAuthentication
import SwiftUI

/// Face ID / Touch ID / cihaz parolası ile uygulama kilidi (iOS'a özgü; Android'de `biometricLockEnabled` ayarının karşılığı).
enum AppLock {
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

    var body: some View {
        ZStack {
            GFColor.background.ignoresSafeArea()
            VStack(spacing: 24) {
                AppLogo(size: 84)
                VStack(spacing: 6) {
                    Text(L("kilit_baslik")).font(.title2.bold()).foregroundStyle(GFColor.textPrimary)
                    Text(L("kilit_aciklama")).font(.subheadline).foregroundStyle(GFColor.textMuted)
                }
                Button {
                    Task { await unlock() }
                } label: {
                    Label(L("kilidi_ac"), systemImage: AppLock.symbol)
                        .font(.headline)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(GFColor.accent)
                .disabled(authenticating)
            }
        }
        .task { await unlock() }
    }

    private func unlock() async {
        guard !authenticating else { return }
        authenticating = true
        defer { authenticating = false }
        if await AppLock.authenticate() { onUnlock() }
    }
}
