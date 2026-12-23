import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision
import VisionKit

/// Fiş fotoğrafından metin okur (Android ML Kit karşılığı: Apple Vision) ve `ReceiptTextAnalyzer` ile toplamı bulur.
enum ReceiptRecognizer {
    struct Outcome {
        let image: UIImage
        let result: ReceiptScanResult?
    }

    /// Saklanan fiş fotoğrafının en uzun kenarı (Android `OCR_LONG_SIDE`).
    private static let longSide: CGFloat = 1800
    /// Metin tanıma için en uzun kenar: uzun fişlerde küçük rakamlar okunabilsin diye saklanandan büyük tutulur.
    private static let recognitionLongSide: CGFloat = 4096

    /// Fişte sık geçen sözcükler: dil düzeltmesi açık geçişte bunlar sözlük dışı sayılıp bozulmasın.
    private static let receiptWords = ["TOPLAM", "TOPKDV", "TOP", "KDV", "ARA TOPLAM", "GENEL TOPLAM", "NAKİT", "NAKIT",
                                       "KREDİ KARTI", "PARA ÜSTÜ", "ÖDENECEK", "İNDİRİM", "FİŞ", "TARİH", "SAAT",
                                       "MATRAH", "ADET", "TOTAL", "SUBTOTAL", "VAT", "TAX", "SUMME", "MWST"]

    static func analyze(_ image: UIImage, country: AppCountry, currencyCode: String) async -> Outcome {
        let stored = downscaled(image, longSide: longSide)
        let source = downscaled(image, longSide: recognitionLongSide)
        let script = ReceiptScript.choose(L10n.locale.language.languageCode?.identifier, country.locale.region?.identifier, currencyCode)
        let analyzer = ReceiptTextAnalyzer(locale: country.locale)

        // 1. geçiş: özgün fotoğraf, dil düzeltmesi kapalı (rakamlar olduğu gibi okunur).
        let plainLines = await recognizeLines(source, script: script, country: country, languageCorrection: false)
        let plain = plainLines.isEmpty ? nil : analyzer.analyze(lines: plainLines)
        if let plain, plain.validationStatus == .exactMatch { return Outcome(image: stored, result: plain) }

        // 2. geçiş: gri tonlu, kontrastı artırılmış fotoğraf (soluk termal kâğıt), fiş sözcükleriyle dil düzeltmesi.
        // İki okumadan kalemlerle daha iyi doğrulanan seçilir.
        guard let enhancedImage = await Task.detached(priority: .userInitiated, operation: { enhanced(source) }).value else { return Outcome(image: stored, result: plain) }
        let enhancedLines = await recognizeLines(enhancedImage, script: script, country: country, languageCorrection: true)
        let second = enhancedLines.isEmpty ? nil : analyzer.analyze(lines: enhancedLines)
        return Outcome(image: stored, result: rank(second) > rank(plain) ? second : plain)
    }

    /// Okumanın güvenilirliği: kalemlerle tam uyuşan toplam > kısmi uyuşan > yalnızca toplam > hiçbir şey.
    private static func rank(_ result: ReceiptScanResult?) -> Int {
        guard let result, result.totalAmount != nil else { return 0 }
        switch result.validationStatus {
        case .exactMatch: return 3
        case .totalFoundPartialItems: return 2
        case .needsReview: return 1
        }
    }

    /// Görüntüdeki koordinatlı metin satırları (raf etiketi okuması da bu altyapıyı kullanır).
    static func lines(in image: UIImage, country: AppCountry, currencyCode: String) async -> [OcrLine] {
        let prepared = downscaled(image, longSide: recognitionLongSide)
        let script = ReceiptScript.choose(L10n.locale.language.languageCode?.identifier, country.locale.region?.identifier, currencyCode)
        return await recognizeLines(prepared, script: script, country: country, languageCorrection: false)
    }

    private static func recognizeLines(_ image: UIImage, script: ReceiptScript, country: AppCountry,
                                       languageCorrection: Bool) async -> [OcrLine] {
        guard let cgImage = image.cgImage else { return [] }
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let orientation = CGImagePropertyOrientation(image.imageOrientation)

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = languageCorrection
                if languageCorrection { request.customWords = receiptWords }
                request.automaticallyDetectsLanguage = true
                // Fişin en küçük yazısı (birim fiyat, KDV oranı) da okunsun.
                request.minimumTextHeight = 0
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
                let w = Double(rotated ? height : width)
                let h = Double(rotated ? width : height)
                // Vision köşeleri 0...1 ve sol alttan başlar; Android gibi sol üst kökenli piksele çevrilir.
                func point(_ p: CGPoint) -> OcrQuad.Point { OcrQuad.Point(x: Double(p.x) * w, y: (1 - Double(p.y)) * h) }
                let quads = (request.results ?? []).compactMap { observation -> OcrQuad? in
                    guard let text = observation.topCandidates(1).first?.string, !text.isEmpty else { return nil }
                    return OcrQuad(text: text, topLeft: point(observation.topLeft), topRight: point(observation.topRight),
                                   bottomRight: point(observation.bottomRight), bottomLeft: point(observation.bottomLeft))
                }
                // Eğik fotoğrafta sağdaki tutarlar komşu satıra kaymasın diye satırlar düzleştirilir.
                continuation.resume(returning: OcrDeskew.lines(quads))
            }
        }
    }

    /// Gri ton + kontrast + keskinleştirme: soluk ya da gölgeli termal fişte rakamlar belirginleşir.
    private static func enhanced(_ image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let input = CIImage(cgImage: cgImage)
        let controls = CIFilter.colorControls()
        controls.inputImage = input
        controls.saturation = 0
        controls.contrast = 1.4
        controls.brightness = 0.03
        let sharpen = CIFilter.sharpenLuminance()
        sharpen.inputImage = controls.outputImage
        sharpen.sharpness = 0.5
        guard let output = sharpen.outputImage,
              let rendered = ciContext.createCGImage(output, from: input.extent) else { return nil }
        return UIImage(cgImage: rendered, scale: 1, orientation: image.imageOrientation)
    }

    private static let ciContext = CIContext()

    private static func preferredLanguages(_ script: ReceiptScript, country: AppCountry) -> [String] {
        switch script {
        case .japanese: return ["ja-JP", "en-US"]
        case .korean: return ["ko-KR", "en-US"]
        case .chinese:
            // Hong Kong ve Tayvan fişleri geleneksel Çince basılır.
            if country == .HONG_KONG || country == .TAIWAN || country == .MACAU { return ["zh-Hant", "zh-Hans", "en-US"] }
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

    private static func downscaled(_ image: UIImage, longSide: CGFloat) -> UIImage {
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
            // Uzun fiş birden çok sayfada çekildiyse sayfalar alt alta birleştirilir (toplam son sayfada olabilir).
            guard scan.pageCount > 0 else { onCancel(); return }
            onScan(Self.stitched((0..<scan.pageCount).map { scan.imageOfPage(at: $0) }))
        }

        /// Sayfaları ilk sayfanın genişliğine ölçekleyip üst üste koyar (en çok 4 sayfa).
        static func stitched(_ pages: [UIImage]) -> UIImage {
            let pages = Array(pages.prefix(4))
            guard pages.count > 1, let first = pages.first else { return pages[0] }
            let width = first.size.width
            let heights = pages.map { $0.size.height * width / max($0.size.width, 1) }
            let format = UIGraphicsImageRendererFormat()
            format.scale = first.scale
            let size = CGSize(width: width, height: heights.reduce(0, +))
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                var y: CGFloat = 0
                for (page, height) in zip(pages, heights) {
                    page.draw(in: CGRect(x: 0, y: y, width: width, height: height))
                    y += height
                }
            }
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { onCancel() }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { onCancel() }
    }
}
