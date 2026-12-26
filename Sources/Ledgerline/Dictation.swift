import AVFoundation
import AppKit
import Speech

/// Push to talk. No wake word and no network speech fallback. Raw audio
/// flows into Apple's local recognizer and is never written to a file.
@MainActor final class Dictation {
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var token: UUID?
    private var installed = false
    private var onEnd: ((Bool, String?) -> Void)?
    private var timeout: Task<Void, Never>?
    private var silence: Task<Void, Never>?
    private var heard = false
    private var stopping = false

    func start(
        onReady: @escaping () -> Void, onText: @escaping (String) -> Void, onEnd: @escaping (Bool, String?) -> Void
    ) {
        guard token == nil else { return }
        let id = UUID()
        token = id
        self.onEnd = onEnd
        heard = false
        stopping = false
        Task {
            let mic = await AVCaptureDevice.requestAccess(for: .audio)
            guard token == id else { return }
            guard mic else {
                finish(
                    false,
                    "Microphone access is off. Enable it for Ledgerline in Privacy & Security, or type a request.")
                return
            }
            let status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning: status) }
            }
            guard token == id else { return }
            guard status == .authorized else {
                finish(false, "Allow Speech Recognition in Privacy & Security, or use the keyboard.")
                return
            }
            guard
                let speech = [Locale.current, Locale(identifier: "en-US"), Locale(identifier: "en-CA")]
                    .filter({ $0.language.languageCode?.identifier == "en" })
                    .compactMap({ SFSpeechRecognizer(locale: $0) }).first(where: {
                        $0.supportsOnDeviceRecognition && $0.isAvailable
                    })
            else {
                finish(
                    false,
                    "On-device English dictation is unavailable. Enable English Dictation in Keyboard settings and try again."
                )
                return
            }
            self.recognizer = speech
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.requiresOnDeviceRecognition = true
            req.shouldReportPartialResults = true
            req.taskHint = .dictation
            req.contextualStrings = [
                "WACC", "EBITDA", "EBIT", "DCF", "basis points", "capex", "FCFF", "terminal growth", "debt",
                "valuation", "cash flow", "sensitivity",
            ]
            request = req
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else {
                finish(false, "No microphone is available.")
                return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in req.append(buffer) }
            installed = true
            engine.prepare()
            do { try engine.start() } catch {
                finish(false, error.localizedDescription)
                return
            }
            task = speech.recognitionTask(with: req) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let final = result?.isFinal == true
                let message = error?.localizedDescription
                Task { @MainActor in
                    guard let self, self.token == id else { return }
                    if let text, !text.isEmpty {
                        self.heard = true
                        onText(text)
                        if !self.stopping {
                            self.silence?.cancel()
                            self.silence = Task {
                                try? await Task.sleep(for: .milliseconds(1650))
                                if !Task.isCancelled, self.token == id { self.stop(submit: true) }
                            }
                        }
                    }
                    if final { self.finish(self.heard, nil) } else if let message { self.finish(false, message) }
                }
            }
            onReady()
            timeout = Task {
                try? await Task.sleep(for: .seconds(35))
                if !Task.isCancelled, token == id { stop(submit: true) }
            }
        }
    }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        if installed {
            engine.inputNode.removeTap(onBus: 0)
            installed = false
        }
        request?.endAudio()
    }
    func stop(submit: Bool) {
        guard let id = token else { return }
        guard submit, task != nil else {
            finish(false, nil)
            return
        }
        guard !stopping else { return }
        stopping = true
        stopAudio()
        timeout?.cancel()
        timeout = Task {
            try? await Task.sleep(for: .milliseconds(650))
            if !Task.isCancelled, token == id {
                finish(heard, heard ? nil : "I didn’t hear a request. Try again or type it.")
            }
        }
    }
    private func finish(_ submit: Bool, _ error: String?) {
        guard token != nil else { return }
        token = nil
        timeout?.cancel()
        silence?.cancel()
        stopAudio()
        task?.cancel()
        task = nil
        request = nil
        recognizer = nil
        let callback = onEnd
        onEnd = nil
        callback?(submit, error)
    }
}
