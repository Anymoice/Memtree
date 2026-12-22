import AVFAudio
import Foundation
import MindAnkiCore
import NaturalLanguage
import Observation

/// Pure-local, zero-network Apple `AVSpeechSynthesizer` engine with automatic
/// language detection (`NaturalLanguage`) for flashcard pronunciation across macOS & iOS.
@MainActor
@Observable
final class SpeechManager: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechManager()

    private let synthesizer = AVSpeechSynthesizer()
    private(set) var isSpeaking = false

    override private init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggleSpeak(_ rawText: String) {
        if synthesizer.isSpeaking {
            stop()
        } else {
            speak(rawText)
        }
    }

    func speak(_ rawText: String) {
        let stripped = MathAndMediaFormatter.stripImageMarkdown(ClozeRenderer.plainText(rawText))
            .replacingOccurrences(of: #"[*_`~]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty else { return }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)
        #endif

        let utterance = AVSpeechUtterance(string: stripped)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        if let voiceLang = Self.detectVoiceLanguage(for: stripped),
           let voice = AVSpeechSynthesisVoice(language: voiceLang) {
            utterance.voice = voice
        }
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    private static func detectVoiceLanguage(for text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let dominant = recognizer.dominantLanguage else { return "zh-CN" }
        return switch dominant {
        case .simplifiedChinese: "zh-CN"
        case .traditionalChinese: "zh-TW"
        case .english: "en-US"
        case .japanese: "ja-JP"
        case .korean: "ko-KR"
        case .french: "fr-FR"
        case .german: "de-DE"
        case .spanish: "es-ES"
        default: dominant.rawValue
        }
    }

    // MARK: - AVSpeechSynthesizerDelegate

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.isSpeaking = false
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.isSpeaking = false
        }
    }
}
