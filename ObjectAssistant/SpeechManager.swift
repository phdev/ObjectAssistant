import Foundation
import Speech
import AVFoundation

@MainActor
class SpeechManager: ObservableObject {
    @Published var spokenCommand = ""
    @Published var isListening = false
    @Published var commandReady = false

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private var hasInputTap = false
    private var activeSessionID = 0
    private var silenceTask: Task<Void, Never>?
    private let silenceTimeout: TimeInterval = 2.0
    private var lastSpeechActivityAt = Date()
    private var hasSpeechStarted = false

    private static let captureIntentPhrases: [String] = [
        "tell me about",
        "what is",
        "what's",
        "what are",
        "can you identify",
        "identify",
        "i'd like to learn",
        "i would like to learn",
        "look at this",
        "look at that",
        "what do you see",
        "what can you see",
        "describe",
        "explain",
        "what's this",
        "what's that",
        "what is this",
        "what is that",
        "recognize",
        "analyse",
        "analyze",
    ]

    func hasCaptureIntent(_ text: String) -> Bool {
        let lower = text.lowercased()
        return Self.captureIntentPhrases.contains { lower.contains($0) }
    }

    func requestPermissions(completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    completion(false)
                    return
                }
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        completion(granted)
                    }
                }
            }
        }
    }

    func startListening() {
        spokenCommand = ""
        commandReady = false
        hasSpeechStarted = false
        lastSpeechActivityAt = Date()
        startRecognition { [weak self] transcript in
            guard let self else { return }
            self.spokenCommand = transcript
            if !transcript.isEmpty && !self.hasSpeechStarted {
                self.hasSpeechStarted = true
            }
        }
        scheduleSilenceTimeout()
    }

    func stopListening() {
        activeSessionID += 1
        silenceTask?.cancel()
        silenceTask = nil
        audioEngine.stop()
        if hasInputTap {
            audioEngine.inputNode.removeTap(onBus: 0)
            hasInputTap = false
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
    }

    // MARK: - Private

    private func startRecognition(onTranscript: @escaping (String) -> Void) {
        guard let speechRecognizer, speechRecognizer.isAvailable else { return }

        stopListening()
        let sessionID = activeSessionID

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        self.recognitionRequest = request

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            return
        }

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            request.append(buffer)
            guard let self else { return }
            if self.hasAudibleSpeech(in: buffer) {
                Task { @MainActor in
                    guard self.activeSessionID == sessionID else { return }
                    self.lastSpeechActivityAt = Date()
                }
            }
        }
        hasInputTap = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            return
        }

        isListening = true

        recognitionTask = speechRecognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            guard self.activeSessionID == sessionID else { return }
            if let result {
                let transcript = result.bestTranscription.formattedString
                Task { @MainActor in
                    guard self.activeSessionID == sessionID else { return }
                    onTranscript(transcript)
                }
            }
            if error != nil {
                Task { @MainActor in
                    guard self.activeSessionID == sessionID else { return }
                    if self.hasSpeechStarted && !self.spokenCommand.isEmpty {
                        self.commandReady = true
                    }
                    self.stopListening()
                }
            }
        }
    }

    private func scheduleSilenceTimeout() {
        silenceTask?.cancel()
        let sessionID = activeSessionID
        silenceTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                if self.activeSessionID != sessionID { return }
                if self.hasSpeechStarted,
                   Date().timeIntervalSince(self.lastSpeechActivityAt) >= self.silenceTimeout {
                    self.commandReady = true
                    self.stopListening()
                    return
                }
            }
        }
    }

    private func hasAudibleSpeech(in buffer: AVAudioPCMBuffer) -> Bool {
        guard let channelData = buffer.floatChannelData else { return false }
        let channel = channelData[0]
        let frameLength = Int(buffer.frameLength)
        if frameLength == 0 { return false }

        var sumSquares: Float = 0
        for i in 0..<frameLength {
            let sample = channel[i]
            sumSquares += sample * sample
        }
        let rms = sqrt(sumSquares / Float(frameLength))
        return rms > 0.01
    }
}
