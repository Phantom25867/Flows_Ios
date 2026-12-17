import SwiftUI
import UIKit
import Vision
import VisionKit

/// Fiş fotoğrafından metin okur (Android ML Kit karşılığı: Apple Vision) ve `ReceiptTextAnalyzer` ile toplamı bulur.
enum ReceiptRecognizer {
    struct Outcome {
        let image: UIImage
        let result: ReceiptScanResult?
    }

    /// Tanıma için en uzun kenar (Android `OCR_LONG_SIDE`).
    private static let longSide: CGFloat = 1800

    static func analyze(_ image: UIImage, country: AppCountry, currencyCode: String) async -> Outcome {
        let prepared = downscaled(image)
        let script = ReceiptScript.choose(L10n.locale.language.languageCode?.identifier, country.locale.region?.identifier, currencyCode)
        let lines = await recognizeLines(prepared, script: script, country: country)
        guard !lines.isEmpty else { return Outcome(image: prepared, result: nil) }
        let result = ReceiptTextAnalyzer(locale: country.locale).analyze(lines: lines)
        return Outcome(image: prepared, result: result)
    }

    /// Görüntüdeki koordinatlı metin satırları (raf etiketi okuması da bu altyapıyı kullanır).
    static func lines(in image: UIImage, country: AppCountry, currencyCode: String) async -> [OcrLine] {
        let prepared = downscaled(image)
        let script = ReceiptScript.choose(L10n.locale.language.languageCode?.identifier, country.locale.region?.identifier, currencyCode)
        return await recognizeLines(prepared, script: script, country: country)
    }

    private static func recognizeLines(_ image: UIImage, script: ReceiptScript, country: AppCountry) async -> [OcrLine] {
        guard let cgImage = image.cgImage else { return [] }
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let orientation = CGImagePropertyOrientation(image.imageOrientation)

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                request.automaticallyDetectsLanguage = true
                let supported = (try? request.supportedRecognitionLanguages()) ?? []
                request.recognitionLanguages = recognitionLanguages(script, country: country, supported: supported)

                let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation)
                do {
                    try handler.perform([request])
                } catch {
                    continuation.resume(returning: [])
                    return
                }
                // Yönlendirme uygulanmış görüntüde boyutlar yer değiştirebilir.
                let rotated = [.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
                let w = rotated ? height : width
                let h = rotated ? width : height
                let lines = (request.results ?? []).compactMap { observation -> OcrLine? in
                    guard let text = observation.topCandidates(1).first?.string, !text.isEmpty else { return nil }
                    // Vision kutusu 0...1 ve sol alttan başlar; Android gibi sol üst kökenli piksele çevrilir.
                    let box = observation.boundingBox
                    return OcrLine(text: text,
                                   left: Int(box.minX * w), top: Int((1 - box.maxY) * h),
                                   right: Int(box.maxX * w), bottom: Int((1 - box.minY) * h))
                }
                continuation.resume(returning: lines)
            }
        }
    }

    private static func preferredLanguages(_ script: ReceiptScript, country: AppCountry) -> [String] {
        switch script {
        case .japanese: return ["ja-JP", "en-US"]
        case .korean: return ["ko-KR", "en-US"]
        case .chinese:
            // Hong Kong ve Tayvan fişleri geleneksel Çince basılır.
            if country == .HONG_KONG || country == .TAIWAN { return ["zh-Hant", "zh-Hans", "en-US"] }
            return ["zh-Hans", "zh-Hant", "en-US"]
        case .latin:
            // Önce fişin basıldığı ülkenin dili, sonra uygulama dili (Android ML Kit Latin modeli dil seçmez).
            let app = L10n.locale.identifier.replacingOccurrences(of: "_", with: "-")
            return [country.localeTag, app, "tr-TR", "en-US", "de-DE", "fr-FR", "es-ES", "pt-BR", "it-IT", "pl-PL"]
        }
    }

    /// Vision'ın desteklediği dillere eşler: tam etiket yoksa aynı dilin desteklenen bölgesi alınır
    /// ("pt-PT" → "pt-BR", "nb-NO" → "no-NO"). Desteklenmeyen diller (el-GR, az-AZ…) düşer.
    static func recognitionLanguages(_ script: ReceiptScript, country: AppCountry, supported: [String]) -> [String] {
        func language(_ tag: String) -> String {
            let code = tag.split(separator: "-").first.map(String.init)?.lowercased() ?? tag.lowercased()
            return code == "nb" || code == "nn" ? "no" : code
        }
        var result: [String] = []
        for wanted in preferredLanguages(script, country: country) {
            let matches = supported.contains(wanted) ? [wanted] : supported.filter { language($0) == language(wanted) }
            for tag in matches where !result.contains(tag) { result.append(tag) }
        }
        return result
    }

    private static func downscaled(_ image: UIImage) -> UIImage {
        let size = image.size
        let scale = min(1, longSide / max(size.width, size.height))
        guard scale < 1 else { return image }
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

/// VisionKit belge kamerası: kenarları bulur, perspektifi düzeltir.
struct DocumentCameraView: UIViewControllerRepresentable {
    let onScan: (UIImage) -> Void
    let onCancel: () -> Void

    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan, onCancel: onCancel) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onScan: (UIImage) -> Void
        let onCancel: () -> Void

        init(onScan: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onScan = onScan
            self.onCancel = onCancel
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            // Uzun fişler birden çok sayfa olabilir; ilk sayfa kullanılır (Android tek fotoğraf çeker).
            guard scan.pageCount > 0 else { onCancel(); return }
            onScan(scan.imageOfPage(at: 0))
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { onCancel() }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { onCancel() }
    }
}
