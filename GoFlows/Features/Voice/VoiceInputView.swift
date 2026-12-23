import AVFoundation
import Speech
import SwiftUI

/// Uygulama içi ses tanıma (Android `VoiceInputOverlay`): mikrofonu dinler, canlı metni ve ses dalgasını gösterir.
/// Konuşma bitince (sessizlik, "Bitir" ya da tanıyıcının son sonucu) metni `onResult` ile verir.
@MainActor
@Observable
final class VoiceRecognizer {
    enum Phase: Equatable {
        case idle, listening, processing
        case failed(String)
        case permissionNeeded
    }

    private(set) var phase: Phase = .idle
    private(set) var transcript = ""
    /// 0...1 arası ses seviyesi (dalga efekti için).
    private(set) var level: Float = 0

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceTask: Task<Void, Never>?
    private var finished = false
    var onResult: ((String) -> Void)?

    func start(locale: Locale) async {
        finished = false
        transcript = ""
        let granted = await Self.requestPermissions()
        // İzin beklenirken sayfa kapatıldıysa (`cancel`) mikrofon açılmaz; yoksa kayıt görünmeden sürerdi.
        guard !finished, !Task.isCancelled else { return }
        guard granted else {
            phase = .permissionNeeded
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: locale)
                ?? SFSpeechRecognizer(locale: Locale(identifier: L10n.languageCode)) ?? SFSpeechRecognizer(),
              recognizer.isAvailable else {
            phase = .failed(L("voice_error_generic"))
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.addsPunctuation = false
            // Cihazda tanıma varsa internet gerekmez.
            if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
            self.request = request

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                request.append(buffer)
                let level = Self.level(of: buffer)
                Task { @MainActor in self?.level = level }
            }
            engine.prepare()
            try engine.start()
            phase = .listening

            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal ?? false
                let nsError = error as NSError?
                Task { @MainActor in self?.handle(text: text, isFinal: isFinal, error: nsError) }
            }
        } catch {
            stopAudio()
            phase = .failed(L("voice_error_generic"))
        }
    }

    /// "Bitir": dinlemeyi bitirir; tanıyıcı son sonucu verince metin iletilir.
    func finish() {
        guard phase == .listening else { return }
        phase = .processing
        stopAudio()
        request?.endAudio()
        // Tanıyıcı son sonucu geciktirirse eldeki metinle devam edilir.
        silenceTask?.cancel()
        silenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.deliver()
        }
    }

    func cancel() {
        finished = true
        silenceTask?.cancel()
        task?.cancel()
        stopAudio()
    }

    private func handle(text: String?, isFinal: Bool, error: NSError?) {
        guard !finished else { return }
        if let text, !text.isEmpty {
            transcript = text
            scheduleSilenceTimeout()
        }
        if isFinal {
            deliver()
        } else if let error {
            stopAudio()
            if !transcript.isEmpty {
                deliver()
            } else {
                finished = true
                // 1110: konuşma algılanmadı; 1101/203: ağ veya tanıma hatası.
                let noSpeech = error.domain == "kAFAssistantErrorDomain" && [1110, 203].contains(error.code)
                let network = error.domain == NSURLErrorDomain || (error.domain == "kAFAssistantErrorDomain" && error.code == 1101)
                let message: String
                if noSpeech {
                    message = L("voice_error_no_match")
                } else if network {
                    message = L("voice_error_network")
                } else {
                    message = L("voice_error_generic")
                }
                phase = .failed(message)
            }
        }
    }

    /// Konuşma 2 sn durursa otomatik bitirilir (Android tanıyıcısının davranışı).
    private func scheduleSilenceTimeout() {
        guard phase == .listening else { return }
        silenceTask?.cancel()
        silenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    private func deliver() {
        guard !finished else { return }
        finished = true
        silenceTask?.cancel()
        task?.finish()
        stopAudio()
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            phase = .failed(L("voice_error_no_match"))
        } else {
            phase = .processing
            onResult?(text)
        }
    }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func requestPermissions() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    /// Tampondaki RMS gücü (dBFS) yaklaşık -50...-10 aralığından 0...1'e çevrilir.
    nonisolated private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<count { sum += data[i] * data[i] }
        let rms = (sum / Float(count)).squareRoot()
        let db = 20 * log10(max(rms, 0.000_01))
        return min(max((db + 50) / 40, 0), 1)
    }
}

/// Tam ekran sesle giriş (Android `VoiceInputOverlay`): söylenenler canlı yazılır, dalga ve mikrofon halkaları
/// ses şiddetiyle büyür.
struct VoiceInputView: View {
    let onResult: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var recognizer = VoiceRecognizer()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(GFColor.textSecondary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(L("kapat"))
            }
            Text(headline)
                .font(.system(size: isError ? 18 : 24, weight: .bold))
                .foregroundStyle(GFColor.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.top, 12)
            if !isError {
                Text(L("voice_prompt"))
                    .font(.system(size: 14))
                    .foregroundStyle(GFColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
            }

            Text(recognizer.transcript)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(GFColor.textPrimary)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            VoiceWave(level: recognizer.level, active: isListening)
                .frame(height: 120)
                .accessibilityHidden(true)
            VoiceMicButton(level: recognizer.level, isListening: isListening,
                           isProcessing: recognizer.phase == .processing, isError: isError, action: micTapped)
                .padding(.top, 16)
            actions
                .frame(minHeight: 56)
                .padding(.vertical, 24)
        }
        .padding(.horizontal, 20)
        .background {
            ZStack {
                GFColor.background
                LinearGradient(colors: [GFColor.accent.opacity(0.10), .clear], startPoint: .top, endPoint: .center)
            }
            .ignoresSafeArea()
        }
        .task {
            recognizer.onResult = { text in
                dismiss()
                onResult(text)
            }
            await recognizer.start(locale: L10n.speechLocale)
        }
        .onDisappear { recognizer.cancel() }
    }

    private var isListening: Bool { recognizer.phase == .listening || recognizer.phase == .idle }

    private var isError: Bool {
        switch recognizer.phase {
        case .failed, .permissionNeeded: return true
        default: return false
        }
    }

    private var headline: String {
        switch recognizer.phase {
        case .idle, .listening: return L("voice_listening")
        case .processing: return L("voice_processing")
        case .failed(let message): return message
        case .permissionNeeded: return L("voice_permission_needed")
        }
    }

    /// Dinlerken bitirir, hatada yeniden dener.
    private func micTapped() {
        switch recognizer.phase {
        case .listening: recognizer.finish()
        case .failed: retry()
        default: break
        }
    }

    private func retry() {
        Task { await recognizer.start(locale: L10n.speechLocale) }
    }

    @ViewBuilder
    private var actions: some View {
        switch recognizer.phase {
        case .idle, .listening:
            outlined(L("voice_finish"), color: GFColor.accent) { recognizer.finish() }
        case .failed:
            HStack(spacing: 12) {
                outlined(L("iptal"), color: GFColor.textSecondary) { dismiss() }
                filled(L("tekrar_dene"), action: retry)
            }
        case .permissionNeeded:
            HStack(spacing: 12) {
                outlined(L("iptal"), color: GFColor.textSecondary) { dismiss() }
                filled(L("voice_open_settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    dismiss()
                }
            }
        case .processing:
            EmptyView()
        }
    }

    private func outlined(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .overlay(Capsule().stroke(color.opacity(0.6)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func filled(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(GFColor.onAccent)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(GFColor.accent, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Mikrofon: dinlerken ses şiddetiyle büyüyen halkalar, işlenirken dönen gösterge, hatada kapalı mikrofon.
private struct VoiceMicButton: View {
    let level: Float
    let isListening: Bool
    let isProcessing: Bool
    let isError: Bool
    let action: () -> Void
    @State private var breathe = false

    var body: some View {
        ZStack {
            if isListening {
                ring(scale: outerScale, opacity: 0.12)
                ring(scale: innerScale, opacity: 0.22)
            }
            if isProcessing {
                ProgressView().controlSize(.large).tint(GFColor.accent).offset(y: -66)
            }
            Button(action: action) {
                Image(systemName: isError ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(isError ? GFColor.textPrimary : GFColor.onAccent)
                    .frame(width: 88, height: 88)
                    .background(LinearGradient(colors: fillColors, startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(isProcessing)
            .accessibilityLabel(isListening ? L("voice_finish") : L("tekrar_dene"))
        }
        .frame(width: 168, height: 168)
        .animation(.easeOut(duration: 0.15), value: level)
        .onAppear {
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: true)) { breathe = true }
        }
    }

    private var fillColors: [Color] {
        isError ? [GFColor.cardActive, GFColor.card] : [GFColor.accent, GFColor.accent.opacity(0.85)]
    }

    private var outerScale: CGFloat {
        let base: CGFloat = breathe ? 1.08 : 1
        return base + 0.55 * CGFloat(level)
    }

    private var innerScale: CGFloat {
        let base: CGFloat = breathe ? 1.04 : 1
        return base + 0.30 * CGFloat(level)
    }

    private func ring(scale: CGFloat, opacity: Double) -> some View {
        Circle().fill(GFColor.accent.opacity(opacity)).frame(width: 96, height: 96).scaleEffect(scale)
    }
}

/// Üç katmanlı sinüs dalgası: genlik ses şiddetiyle büyür, uçlar sönümlenir; sessizken ince bir dalga kalır.
/// Hesaplar açık türlerle ayrı fonksiyonlarda yapılır; uzun ifadeler bazı Mac'lerde
/// "unable to type-check this expression in reasonable time" hatası veriyordu.
private struct VoiceWave: View {
    let level: Float
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Layer {
        let frequency: Double
        let speed: Double
        let amplitude: Double
        let opacity: Double
        let width: CGFloat
    }

    private static let layers = [
        Layer(frequency: 1.6, speed: 1.0, amplitude: 1.0, opacity: 1.0, width: 3),
        Layer(frequency: 2.3, speed: -1.4, amplitude: 0.7, opacity: 0.55, width: 2),
        Layer(frequency: 3.2, speed: 1.9, amplitude: 0.45, opacity: 0.35, width: 1.5)
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active || reduceMotion)) { context in
            // 1,4 saniyede bir tam tur.
            let phase: Double = context.date.timeIntervalSinceReferenceDate * 2 * Double.pi / 1.4
            Canvas { canvas, size in
                let gradient = Gradient(colors: [GFColor.accent, GFColor.blue, GFColor.accent])
                let shading = GraphicsContext.Shading.linearGradient(gradient, startPoint: .zero,
                                                                    endPoint: CGPoint(x: size.width, y: 0))
                for layer in Self.layers {
                    var layerContext = canvas
                    layerContext.opacity = layer.opacity
                    layerContext.stroke(path(layer, size: size, phase: phase), with: shading,
                                        style: StrokeStyle(lineWidth: layer.width, lineCap: .round))
                }
            }
        }
    }

    private func path(_ layer: Layer, size: CGSize, phase: Double) -> Path {
        let middle: Double = Double(size.height) / 2
        let idle: Double = active ? 0.06 : 0.02
        let strength: Double = idle + (1 - idle) * Double(level)
        let amplitude: Double = middle * 0.9 * layer.amplitude * strength
        var path = Path()
        var x: Double = 0
        let width = Double(size.width)
        while x <= width + 4 {
            let t: Double = width > 0 ? x / width * 2 - 1 : 0
            // Ortada 1, kenarlarda 0 olan zarf.
            let falloff: Double = 1 - t * t
            let angle: Double = layer.frequency * Double.pi * t * 2 + phase * layer.speed
            let y: Double = middle + amplitude * falloff * falloff * sin(angle)
            let point = CGPoint(x: x, y: y)
            if x == 0 { path.move(to: point) } else { path.addLine(to: point) }
            x += 4
        }
        return path
    }
}
