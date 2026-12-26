import AVFAudio
import Foundation
import Observation
import Speech

/// Native Apple `Speech` + `AVAudioEngine` voice-to-text recognizer for hands-free spoken recall checking.
/// Prefers 100% on-device recognition (`requiresOnDeviceRecognition`) whenever supported by the device locale.
@MainActor
@Observable
final class VoiceRecallRecognizer {
    static let shared = VoiceRecallRecognizer()

    enum LanguageChoice: String, CaseIterable, Identifiable {
        case chinese = "zh-CN"
        case english = "en-US"

        var id: String { rawValue }
        var shortTitle: String {
            switch self {
            case .chinese: "中文"
            case .english: "EN"
            }
        }
    }

    private(set) var isRecording = false
    private(set) var isOnDevice = false
    private(set) var statusMessage: String? = nil
    var language: LanguageChoice = .chinese

    @ObservationIgnored private var audioEngine: AVAudioEngine?
    @ObservationIgnored private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var recognitionTask: SFSpeechRecognitionTask?
    @ObservationIgnored private var onTranscriptUpdate: ((String) -> Void)?
    @ObservationIgnored private var prefixText: String = ""

    private init() {}

    func toggleRecording(existingText: String, onTranscript: @escaping (String) -> Void) {
        if isRecording {
            stop()
        } else {
            Task { @MainActor in
                await start(existingText: existingText, onTranscript: onTranscript)
            }
        }
    }

    func start(existingText: String, onTranscript: @escaping (String) -> Void) async {
        stop()
        statusMessage = nil

        let speechStatus = await Self.requestSpeechAuthorization()
        guard speechStatus == .authorized else {
            statusMessage = "请在系统设置中允许 Memtree 使用「语音识别」权限"
            return
        }

        let micGranted = await AVAudioApplication.requestRecordPermission()
        guard micGranted else {
            statusMessage = "请在系统设置中允许 Memtree 使用「麦克风」权限"
            return
        }

        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language.rawValue)),
              recognizer.isAvailable else {
            statusMessage = "当前语种语音识别暂不可用"
            return
        }

        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            statusMessage = "无法启用麦克风音频会话：\(error.localizedDescription)"
            return
        }
        #endif

        let started: StartedVoiceEngine
        do {
            started = try Self.buildAndStartEngine(supportsOnDevice: recognizer.supportsOnDeviceRecognition)
        } catch let engineError as VoiceEngineSetupError {
            statusMessage = engineError.userMessage
            return
        } catch {
            statusMessage = "录音启动失败：\(error.localizedDescription)"
            return
        }

        isOnDevice = recognizer.supportsOnDeviceRecognition
        let engine = started.engine
        let request = started.request

        let trimmedPrefix = existingText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.prefixText = trimmedPrefix
        self.onTranscriptUpdate = onTranscript
        self.audioEngine = engine
        self.recognitionRequest = request
        self.isRecording = true

        self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let spoken = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errorMessage = error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                if let spoken, !spoken.isEmpty {
                    let combined = self.prefixText.isEmpty ? spoken : "\(self.prefixText) \(spoken)"
                    self.onTranscriptUpdate?(combined)
                }
                if isFinal {
                    self.stop()
                } else if let errorMessage, spoken == nil {
                    self.statusMessage = errorMessage
                    self.stop()
                }
            }
        }
    }

    func stop() {
        if let engine = audioEngine {
            if engine.isRunning {
                engine.stop()
            }
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        onTranscriptUpdate = nil
        isRecording = false
    }

    private struct StartedVoiceEngine: @unchecked Sendable {
        let engine: AVAudioEngine
        let request: SFSpeechAudioBufferRecognitionRequest
    }

    private enum VoiceEngineSetupError: Error {
        case unavailableInput

        var userMessage: String {
            switch self {
            case .unavailableInput: "未检测到可用麦克风输入设备"
            }
        }
    }

    /// Runs outside `@MainActor` so the real-time CoreAudio tap callback never touches actor-isolated state
    /// and no non-Sendable AVAudio/Speech types cross an actor boundary under Swift 6 strict concurrency.
    nonisolated private static func buildAndStartEngine(supportsOnDevice: Bool) throws -> StartedVoiceEngine {
        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if supportsOnDevice {
            request.requiresOnDeviceRecognition = true
        }

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw VoiceEngineSetupError.unavailableInput
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw error
        }
        return StartedVoiceEngine(engine: engine, request: request)
    }

    private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined {
            return current
        }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }
}
