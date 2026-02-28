import SwiftUI
import MWDATCore

struct ContentView: View {
    @StateObject private var wearables = WearablesManager()
    @StateObject private var speech = SpeechManager()
    @StateObject private var tts = TTSManager()

    private let llama = LlamaAPIClient()

    @State private var flowState: FlowState = .notRegistered
    @State private var frozenPhoto: UIImage?
    @State private var identifiedLabel = ""

    enum FlowState {
        case notRegistered
        case registered
        case listening
        case capturing
        case identifying
        case speaking
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                switch flowState {
                case .notRegistered:
                    notRegisteredView
                case .registered:
                    registeredView
                case .listening:
                    listeningView
                case .capturing:
                    capturingView
                case .identifying:
                    identifyingView
                case .speaking:
                    speakingView
                }
            }
            .padding()
            .navigationTitle("Object Assistant")
        }
        .onChange(of: wearables.registrationState) { _, newState in
            if newState == .registered {
                flowState = .registered
            }
        }
        .onChange(of: speech.commandReady) { _, ready in
            guard ready else { return }
            handleVoiceCommand()
        }
        .onChange(of: wearables.capturedPhoto) { _, photo in
            if let photo, flowState == .capturing {
                frozenPhoto = photo
                flowState = .identifying
                identifyAndSpeak(photo)
            }
        }
        .onChange(of: tts.isSpeaking) { _, speaking in
            if !speaking && flowState == .speaking {
                transitionToListening()
            }
        }
    }

    // MARK: - Subviews

    private var notRegisteredView: some View {
        VStack(spacing: 16) {
            Image(systemName: "eyeglasses")
                .font(.system(size: 60))
                .foregroundStyle(.secondary)
            Text("Connect your Ray-Ban Meta glasses to get started.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Connect Glasses") {
                wearables.register()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private var registeredView: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 60))
                .foregroundStyle(.green)
            Text("Glasses connected!")
                .font(.headline)
            Button("Start") {
                startStreamAndListen()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private var listeningView: some View {
        VStack(spacing: 16) {
            // Live camera preview
            if let frame = wearables.currentFrame {
                Image(uiImage: frame)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: 400)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.black)
                    .frame(height: 300)
                    .overlay {
                        ProgressView()
                            .tint(.white)
                    }
            }

            // Pulsing mic indicator
            HStack(spacing: 8) {
                Image(systemName: "mic.fill")
                    .foregroundStyle(.red)
                    .symbolEffect(.pulse, isActive: speech.isListening)
                Text("What would you like to know about?")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if !speech.spokenCommand.isEmpty {
                Text(speech.spokenCommand)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            }

            if let errorMsg = wearables.streamErrorMessage {
                Text(errorMsg)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var capturingView: some View {
        VStack(spacing: 16) {
            if let frame = wearables.currentFrame {
                Image(uiImage: frame)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: 400)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            HStack(spacing: 8) {
                ProgressView()
                Text("Capturing...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var identifyingView: some View {
        VStack(spacing: 16) {
            if let photo = frozenPhoto {
                Image(uiImage: photo)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            HStack(spacing: 8) {
                ProgressView()
                Text("Identifying object...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var speakingView: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let photo = frozenPhoto {
                    Image(uiImage: photo)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 250)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                if !identifiedLabel.isEmpty {
                    Text(identifiedLabel)
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Streamed text area
                Text(tts.displayedText)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                HStack(spacing: 8) {
                    Image(systemName: "speaker.wave.2.fill")
                        .foregroundStyle(.blue)
                        .symbolEffect(.variableColor, isActive: tts.isSpeaking)
                    Text("Speak anytime to ask about something new")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !speech.spokenCommand.isEmpty {
                    Text(speech.spokenCommand)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }
            }
        }
    }

    // MARK: - Actions

    private func startStreamAndListen() {
        speech.requestPermissions { granted in
            guard granted else { return }
            wearables.startStream()
            transitionToListening()
        }
    }

    private func transitionToListening() {
        flowState = .listening
        frozenPhoto = nil
        identifiedLabel = ""
        speech.startListening()
    }

    private func handleVoiceCommand() {
        let command = speech.spokenCommand

        // If TTS is speaking, stop it first
        if tts.isSpeaking {
            tts.stopSpeaking()
        }

        // Check if the command has capture intent
        if speech.hasCaptureIntent(command) {
            // Capture a new photo and identify
            flowState = .capturing
            wearables.capturePhoto()
        } else {
            // No capture intent — just stop TTS and return to listening
            transitionToListening()
        }
    }

    private func identifyAndSpeak(_ image: UIImage) {
        Task {
            let description: String
            do {
                description = try await llama.describeImage(image)
            } catch {
                description = "I wasn't able to identify this object at this time. Please check your network connection and API key, then try again."
            }

            identifiedLabel = "Identified Object"

            flowState = .speaking
            speech.startListening() // Resume listening for interrupts
            tts.speak(description)
        }
    }
}

#Preview {
    ContentView()
}
