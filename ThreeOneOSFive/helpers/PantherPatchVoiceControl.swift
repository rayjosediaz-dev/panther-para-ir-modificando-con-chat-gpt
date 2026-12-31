import Foundation
import Speech
import AVFoundation

/// Reconocimiento voluntario de una orden corta. No escucha en segundo plano.
@MainActor
final class PantherPatchVoiceControl: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var recognizedPhrase = ""
    @Published private(set) var errorMessage: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "es-ES"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var finalized = false
    private var listeningGeneration = 0

    func start() {
        guard !isListening else { return }
        errorMessage = nil
        recognizedPhrase = ""
        listeningGeneration += 1
        let generation = listeningGeneration
        SFSpeechRecognizer.requestAuthorization { [weak self] speechStatus in
            AVAudioSession.sharedInstance().requestRecordPermission { allowed in
                Task { @MainActor [weak self] in
                    guard let self, generation == self.listeningGeneration else { return }
                    guard speechStatus == .authorized && allowed else {
                        self.errorMessage = "Autoriza el micrófono y el reconocimiento de voz en Ajustes."
                        return
                    }
                    self.beginRecognition()
                }
            }
        }
    }

    private func beginRecognition() {
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "El reconocimiento de voz no está disponible ahora."
            return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.record, mode: .measurement, options: .duckOthers)
            try AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = false
            self.request = request
            let input = audioEngine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
                request?.append(buffer)
            }
            audioEngine.prepare()
            try audioEngine.start()
            isListening = true
            finalized = false
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor [weak self] in
                    guard let self, !self.finalized else { return }
                    if let result, result.isFinal {
                        self.finalized = true
                        let phrase = result.bestTranscription.formattedString
                        self.stop()
                        self.recognizedPhrase = phrase
                    } else if error != nil {
                        self.errorMessage = "No se pudo reconocer la voz. Vuelve a intentarlo."
                        self.stop()
                    }
                }
            }
        } catch {
            stop()
            errorMessage = "No se pudo iniciar el micrófono: \(error.localizedDescription)"
        }
    }

    func stop() {
        listeningGeneration += 1
        finalized = true
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
