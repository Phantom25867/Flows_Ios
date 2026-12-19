import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

/// Ayarlar'daki dokunulabilir profil resmi (Android `SettingsScreen` profil kartı):
/// dokununca galeriden seçme ya da kamerayla çekme seçenekleri açılır.
/// Fotoğraf yalnızca bu cihazda saklanır (bkz. `ProfilePhotoStore`).
struct ProfilePhotoButton: View {
    @Bindable var store: FinanceStore
    /// Kısa bilgi metni (Ayarlar'ın alttaki bildirim satırında gösterilir).
    let onMessage: (String) -> Void

    @State private var showSourceDialog = false
    @State private var showGallery = false
    @State private var galleryItem: PhotosPickerItem?
    @State private var showCamera = false

    /// Simülatörde kamera yoktur; o zaman yalnızca galeri seçeneği gösterilir.
    private var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    var body: some View {
        Button { showSourceDialog = true } label: {
            ProfileAvatar(name: store.profileName, photo: store.profilePhoto, size: 52,
                          background: GFColor.accent, foreground: GFColor.onAccent)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(GFColor.accent)
                        .frame(width: 20, height: 20)
                        .background(GFColor.surface, in: Circle())
                        .overlay(Circle().stroke(GFColor.divider, lineWidth: 1))
                        .offset(x: 2, y: 2)
                }
        }
        // Form satırında yalnızca resme dokununca açılsın; ad alanına dokunmak seçenekleri açmasın.
        .buttonStyle(.borderless)
        .accessibilityLabel(L("profil_resmini_degistir"))
        .confirmationDialog(L("profil_resmi"), isPresented: $showSourceDialog, titleVisibility: .visible) {
            Button(L("galeriden_sec")) { showGallery = true }
            if cameraAvailable {
                Button(L("kamerayla_cek")) { openCamera() }
            }
            Button(L("kapat"), role: .cancel) {}
        }
        .photosPicker(isPresented: $showGallery, selection: $galleryItem, matching: .images)
        .onChange(of: galleryItem) { _, item in
            guard let item else { return }
            galleryItem = nil
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                if let data, let image = ProfilePhotoStore.image(from: data) {
                    apply(image)
                } else {
                    onMessage(L("secilen_fotograf_okunamadi"))
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPhotoPicker(onImage: { image in
                showCamera = false
                apply(image)
            }, onCancel: { showCamera = false })
            .ignoresSafeArea()
        }
    }

    private func apply(_ image: UIImage) {
        onMessage(store.setProfilePhoto(image) ? L("profil_resmi_guncellendi") : L("gorsel_kaydedilemedi"))
    }

    /// Kamera izni sorulur; reddedilmişse Android'deki gibi kısa bir uyarı gösterilir.
    private func openCamera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            showCamera = true
        case .notDetermined:
            Task {
                if await AVCaptureDevice.requestAccess(for: .video) {
                    showCamera = true
                } else {
                    onMessage(L("fotograf_cekmek_icin_kamera"))
                }
            }
        default:
            onMessage(L("fotograf_cekmek_icin_kamera"))
        }
    }
}

/// Profil fotoğrafı için sistem kamerası (Android `ActivityResultContracts.TakePicture`).
struct CameraPhotoPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onImage: onImage, onCancel: onCancel) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        if UIImagePickerController.isCameraDeviceAvailable(.front) { picker.cameraDevice = .front }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (UIImage) -> Void
        let onCancel: () -> Void

        init(onImage: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onImage = onImage
            self.onCancel = onCancel
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { onImage(image) } else { onCancel() }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onCancel() }
    }
}
