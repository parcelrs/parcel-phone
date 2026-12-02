// Speech to text for the composer: on-device recognition when the phone has it, live partial results.
import Foundation
import Speech
import AVFoundation

@MainActor
final class Dictation: ObservableObject {
    @Published var listening = false
    @Published var text = ""
    @Published var denied = false

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// The language: the one chosen in Settings, else the phone's first preferred language, else English.
    static var languageId: String {
        get { UserDefaults.standard.string(forKey: "dictation-language") ?? Locale.preferredLanguages.first ?? "en-US" }
        set { UserDefaults.standard.set(newValue, forKey: "dictation-language") }
    }
    static let languages: [(String, String)] = [("tr-TR", "Türkçe"), ("en-US", "English"), ("de-DE", "Deutsch"), ("fr-FR", "Français"), ("es-ES", "Español"), ("it-IT", "Italiano"), ("nl-NL", "Nederlands"), ("ru-RU", "Русский"), ("ar-SA", "العربية")]
    private var recognizer: SFSpeechRecognizer? {
        let wanted = Locale(identifier: Dictation.languageId)
        return SFSpeechRecognizer(locale: wanted) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    func toggle() { if listening { stop() } else { start() } }

    func start() {
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard status == .authorized else { self.denied = true; return }
                AVAudioApplication.requestRecordPermission { ok in Task { @MainActor in if ok { self.begin() } else { self.denied = true } } }
            }
        }
    }

    private func begin() {
        guard let recognizer, recognizer.isAvailable else { denied = true; return }
        stop()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        request = req
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in req.append(buffer) }
        engine.prepare()
        guard (try? engine.start()) != nil else { stop(); return }
        text = ""
        listening = true
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let r = result { self.text = r.bestTranscription.formattedString }
                if error != nil || (result?.isFinal ?? false) { self.stop() }
            }
        }
    }

    func stop() {
        guard listening || engine.isRunning else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil; task = nil
        listening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
