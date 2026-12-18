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
        guard await Self.requestPermissions() else {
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

/// Sesle gider ekleme sayfası.
struct VoiceInputView: View {
    let onResult: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var recognizer = VoiceRecognizer()

    var body: some View {
        VStack(spacing: 24) {
            Capsule().fill(GFColor.textMuted.opacity(0.4)).frame(width: 40, height: 5).padding(.top, 8)

            Text(headline)
                .font(.headline)
                .foregroundStyle(isError ? GFColor.red : GFColor.textPrimary)
                .multilineTextAlignment(.center)

            VoiceWave(level: recognizer.level, active: recognizer.phase == .listening)
                .frame(height: 90)

            Text(recognizer.transcript.isEmpty ? L("voice_prompt") : recognizer.transcript)
                .font(recognizer.transcript.isEmpty ? .subheadline : .title3.weight(.semibold))
                .foregroundStyle(recognizer.transcript.isEmpty ? GFColor.textMuted : GFColor.textPrimary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 60)
                .padding(.horizontal)

            actions
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .background(GFColor.background.ignoresSafeArea())
        .presentationDetents([.medium])
        .presentationDragIndicator(.hidden)
        .task {
            recognizer.onResult = { text in
                dismiss()
                onResult(text)
            }
            await recognizer.start(locale: L10n.locale)
        }
        .onDisappear { recognizer.cancel() }
    }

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

    @ViewBuilder
    private var actions: some View {
        switch recognizer.phase {
        case .listening:
            Button(L("voice_finish")) { recognizer.finish() }
                .buttonStyle(.borderedProminent).tint(GFColor.accent)
        case .failed:
            HStack(spacing: 12) {
                Button(L("iptal")) { dismiss() }
                    .buttonStyle(.bordered)
                Button(L("tekrar_dene")) {
                    Task { await recognizer.start(locale: L10n.locale) }
                }
                .buttonStyle(.borderedProminent).tint(GFColor.accent)
            }
        case .permissionNeeded:
            Button(L("voice_open_settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.borderedProminent).tint(GFColor.accent)
        case .idle, .processing:
            ProgressView().tint(GFColor.accent)
        }
    }
}

/// Ses seviyesine göre yükselen çubuklar.
/// Hesaplar açık türlerle ayrı fonksiyonlarda yapılır; tek satırlık uzun ifade bazı Mac'lerde
/// "unable to type-check this expression in reasonable time" hatası veriyordu.
private struct VoiceWave: View {
    let level: Float
    let active: Bool
    private let bars = 9

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !active)) { context in
            waveBars(at: context.date.timeIntervalSinceReferenceDate)
        }
    }

    private func waveBars(at time: Double) -> some View {
        HStack(alignment: .center, spacing: 6) {
            ForEach(0..<bars, id: \.self) { index in
                Capsule()
                    .fill(barColor)
                    .frame(width: 8, height: barHeight(index: index, time: time))
            }
        }
        .animation(.easeOut(duration: 0.12), value: level)
    }

    private var barColor: Color {
        let opacity: Double = active ? 0.9 : 0.35
        return GFColor.accent.opacity(opacity)
    }

    /// Dinlemiyorken 10 pt; dinlerken ses seviyesi, çubuğun ortaya yakınlığı ve zamanla dalgalanan bir payla uzar.
    private func barHeight(index: Int, time: Double) -> CGFloat {
        guard active else { return 10 }
        let position = Double(index)
        let wave: Double = sin(time * 6.0 + position * 0.8) * 0.5 + 0.5
        let middle: Double = Double(bars - 1) / 2.0
        let center: Double = 1.0 - abs(position - middle) / Double(bars)
        let loudness: Double = Double(level) * 70.0
        let boost: Double = loudness * center * (0.5 + wave * 0.5)
        return CGFloat(10.0 + boost)
    }
}
